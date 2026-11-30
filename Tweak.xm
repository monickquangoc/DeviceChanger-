// Tweak.xm â€” DeviceChanger Pro 5.0 (PER-APP, SAFE ONLY)
//
// AN TOÃ€N:
//   - %ctor cháº¡y trong má»i process (DCPTweak.plist khÃ´ng filter).
//   - Viá»‡c Äáº¦U TIÃŠN: láº¥y currentBundleID, Ä‘á»c EnabledApps tá»« CFPreferences.
//   - KhÃ´ng chá»©a currentBundleID  => return NGAY, chÆ°a cÃ i hook nÃ o.
//   - KhÃ´ng hook file/stat/fopen/access/opendir, khÃ´ng sysctl, khÃ´ng csops,
//     khÃ´ng dlopen, khÃ´ng getenv, khÃ´ng observer toÃ n cá»¥c, khÃ´ng exit().
//
// Hook duy nháº¥t (vÃ  chá»‰ trong app Ä‘Æ°á»£c chá»n):
//   UIDevice, ASIdentifierManager, CLLocationManager, CTCarrier,
//   MGCopyAnswer, IORegistryEntryCreateCFProperty.
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <stdlib.h>
#import <string.h>

#ifdef __cplusplus
extern "C" {
#endif
extern void MSHookFunction(void *symbol, void *replace, void **result);
extern void MSHookMessageEx(Class cls, SEL sel, IMP imp, IMP *result);
#ifdef __cplusplus
}
#endif

#define DCP_DOMAIN CFSTR("com.outcome.devicechangerpro")

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
//  CONFIG
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
static NSDictionary *gConfig = nil;

static NSArray *DCPEnabledBundleIDs(void) {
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
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    @try {
        CFPreferencesAppSynchronize(DCP_DOMAIN);
        NSArray *keys = @[@"Enabled", @"model", @"name", @"version", @"serial",
                          @"idfv", @"idfa", @"carrier", @"lat", @"lon",
                          @"battery", @"batteryState"];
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
    }
    return [out copy];
}

static NSDictionary *DCPConfig(void) {
    if (!gConfig) gConfig = DCPLoadConfig();
    return gConfig ?: @{};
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

static BOOL DCPHas(NSString *key) { return DCPConfig()[key] != nil; }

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

static CFTypeRef DCPRetainString(NSString *s) {
    if (s.length == 0) return NULL;
    return CFBridgingRetain([s copy]);
}

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
//  UIDevice
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
static IMP orig_uid_name = NULL;
static IMP orig_uid_model = NULL;
static IMP orig_uid_systemVersion = NULL;
static IMP orig_uid_idfv = NULL;
static IMP orig_uid_batteryLevel = NULL;
static IMP orig_uid_batteryState = NULL;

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

static NSString *hk_uid_systemVersion(id self, SEL _cmd) {
    NSString *v = (DCPEnabled() ? DCPStr(@"version") : nil);
    if (v.length) return v;
    return orig_uid_systemVersion ? ((NSString *(*)(id, SEL))orig_uid_systemVersion)(self, _cmd) : nil;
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
    if (DCPEnabled() && DCPHas(@"battery")) return (float)DCPDouble(@"battery", -1.0);
    return orig_uid_batteryLevel ? ((float (*)(id, SEL))orig_uid_batteryLevel)(self, _cmd) : -1.0f;
}

// Tráº£ vá» long = NSInteger/UIDeviceBatteryState (khÃ´ng cáº§n import UIKit)
static long hk_uid_batteryState(id self, SEL _cmd) {
    if (DCPEnabled() && DCPHas(@"batteryState")) {
        return (long)[DCPConfig()[@"batteryState"] integerValue];
    }
    return orig_uid_batteryState ? ((long (*)(id, SEL))orig_uid_batteryState)(self, _cmd) : 0;
}

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
//  ASIdentifierManager
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
static IMP orig_idfa = NULL;

static id hk_idfa(id self, SEL _cmd) {
    if (DCPEnabled()) {
        NSString *s = DCPStr(@"idfa");
        if (s.length) {
            NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:s];
            if (uuid) return uuid;
        }
    }
    return orig_idfa ? ((id (*)(id, SEL))orig_idfa)(self, _cmd) : nil;
}

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
//  CLLocationManager
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
static IMP orig_loc_location = NULL;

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

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
//  CTCarrier
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
static IMP orig_carrier_name = NULL;

static NSString *hk_carrier_name(id self, SEL _cmd) {
    NSString *v = (DCPEnabled() ? DCPStr(@"carrier") : nil);
    if (v.length) return v;
    return orig_carrier_name ? ((NSString *(*)(id, SEL))orig_carrier_name)(self, _cmd) : nil;
}

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
//  MGCopyAnswer
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
typedef CFTypeRef (*DCPMG_fn)(CFStringRef);
static DCPMG_fn orig_MGCopyAnswer = NULL;

static CFTypeRef hk_MGCopyAnswer(CFStringRef key) {
    if (key && DCPEnabled()) {
        NSString *k = (__bridge NSString *)key;
        NSString *v = nil;
        if ([k isEqualToString:@"SerialNumber"])    v = DCPStr(@"serial");
        else if ([k isEqualToString:@"ProductType"])    v = DCPStr(@"model");
        else if ([k isEqualToString:@"ProductVersion"]) v = DCPStr(@"version");
        if (v.length) return DCPRetainString(v);
    }
    return orig_MGCopyAnswer ? orig_MGCopyAnswer(key) : NULL;
}

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
//  IOKit
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
typedef CFTypeRef (*DCPIOReg_fn)(uint32_t, CFStringRef, CFAllocatorRef, uint32_t);
static DCPIOReg_fn orig_IOReg = NULL;

static CFTypeRef hk_IOReg(uint32_t entry, CFStringRef key, CFAllocatorRef alloc, uint32_t options) {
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
        }
    }
    return orig_IOReg ? orig_IOReg(entry, key, alloc, options) : NULL;
}

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
//  INSTALL
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
static void DCPHookClass(const char *clsName, const char *selName, IMP imp, IMP *orig) {
    Class cls = objc_getClass(clsName);
    if (!cls) return;
    SEL sel = sel_registerName(selName);
    if (!class_getInstanceMethod(cls, sel)) return;
    MSHookMessageEx(cls, sel, imp, orig);
}

static void DCPHookSymbol(const char *name, void *hook, void **orig) {
    void *sym = dlsym(RTLD_DEFAULT, name);
    if (!sym) {
        if (strcmp(name, "MGCopyAnswer") == 0) {
            void *h = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
            if (!h) h = dlopen("/System/Library/PrivateFrameworks/MobileGestalt.framework/MobileGestalt", RTLD_LAZY);
            if (h) sym = dlsym(h, name);
        } else if (strcmp(name, "IORegistryEntryCreateCFProperty") == 0) {
            void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
            if (h) sym = dlsym(h, name);
        }
    }
    if (sym) MSHookFunction(sym, hook, orig);
}

static void DCPInstallHooks(void) {
    DCPHookClass("UIDevice", "name",                (IMP)hk_uid_name,           &orig_uid_name);
    DCPHookClass("UIDevice", "model",               (IMP)hk_uid_model,          &orig_uid_model);
    DCPHookClass("UIDevice", "systemVersion",       (IMP)hk_uid_systemVersion,  &orig_uid_systemVersion);
    DCPHookClass("UIDevice", "identifierForVendor", (IMP)hk_uid_idfv,           &orig_uid_idfv);
    DCPHookClass("UIDevice", "batteryLevel",        (IMP)hk_uid_batteryLevel,   &orig_uid_batteryLevel);
    DCPHookClass("UIDevice", "batteryState",        (IMP)hk_uid_batteryState,   &orig_uid_batteryState);

    DCPHookClass("ASIdentifierManager", "advertisingIdentifier", (IMP)hk_idfa, &orig_idfa);

    DCPHookClass("CLLocationManager", "location", (IMP)hk_loc_location, &orig_loc_location);

    DCPHookClass("CTCarrier", "carrierName", (IMP)hk_carrier_name, &orig_carrier_name);

    DCPHookSymbol("MGCopyAnswer", (void *)hk_MGCopyAnswer, (void **)&orig_MGCopyAnswer);
    DCPHookSymbol("IORegistryEntryCreateCFProperty", (void *)hk_IOReg, (void **)&orig_IOReg);
}

// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
//  ENTRY POINT â€” gate TRÆ¯á»šC Má»ŒI THá»¨
// â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
%ctor {
    @try {
        NSString *currentBundleID = [[NSBundle mainBundle] bundleIdentifier];
        if (!currentBundleID || currentBundleID.length == 0) return;

        // App há»‡ thá»‘ng Apple: khÃ´ng bao giá» Ä‘á»¥ng.
        if ([currentBundleID hasPrefix:@"com.apple."]) return;

        // KhÃ´ng cÃ³ trong danh sÃ¡ch chá»n: thoÃ¡t ngay, chÆ°a cÃ i hook nÃ o.
        NSArray *enabledApps = DCPEnabledBundleIDs();
        if (![enabledApps containsObject:currentBundleID]) return;

        // App Ä‘Æ°á»£c chá»n.
        gConfig = DCPLoadConfig();
        DCPInstallHooks();
    } @catch (NSException *e) {
        (void)e;
    }
}

