// Tweak.xm - DeviceChanger Pro 6.0
// Loaded ONLY into: com.bee.ios, com.shopee.vn, com.apple.Preferences
// (hardcoded in DCPTweak.plist - no system daemons are touched)
//
// NO anti-jailbreak hooks. NO stat/fopen/sysctl/csops/dyld hooks.
// Config is read with CFPreferences (domain com.outcome.devicechangerpro, user mobile).

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <CoreLocation/CoreLocation.h>
#import <AdSupport/AdSupport.h>
#import <CoreTelephony/CTCarrier.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <string.h>

#define DCP_DOMAIN CFSTR("com.outcome.devicechangerpro")

typedef CFTypeRef (*MGCopyAnswer_t)(CFStringRef);
typedef CFTypeRef (*IOReg_t)(uint32_t entry, CFStringRef key, CFAllocatorRef alloc, uint32_t options);

static MGCopyAnswer_t orig_MGCopyAnswer = NULL;
static IOReg_t orig_IOReg = NULL;
static NSDictionary *gCfg = nil;

extern "C" void MSHookFunction(void *symbol, void *replace, void **result);

// ---------------------------------------------
//  CONFIG
// ---------------------------------------------
static NSDictionary *DCPLoadCfg(void) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    CFPreferencesAppSynchronize(DCP_DOMAIN);

    NSArray *keys = @[@"model", @"name", @"version", @"serial", @"idfv", @"idfa",
                      @"carrier", @"lat", @"lon", @"battery", @"batteryState"];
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

static NSString *DCPStr(NSString *key) {
    id v = gCfg[key];
    if ([v isKindOfClass:[NSString class]]) return v;
    return nil;
}

static BOOL DCPHas(NSString *key) {
    return gCfg[key] != nil;
}

static CFTypeRef DCPRetainedString(NSString *s) {
    if (s.length == 0) return NULL;
    return CFBridgingRetain([s copy]);
}

// ---------------------------------------------
//  C HOOKS: MobileGestalt + IOKit
// ---------------------------------------------
static CFTypeRef hk_MGCopyAnswer(CFStringRef key) {
    @try {
        if (key && gCfg) {
            NSString *k = (__bridge NSString *)key;
            NSString *v = nil;
            if ([k isEqualToString:@"SerialNumber"])        v = DCPStr(@"serial");
            else if ([k isEqualToString:@"ProductType"])    v = DCPStr(@"model");
            else if ([k isEqualToString:@"ProductVersion"]) v = DCPStr(@"version");
            if (v.length) return DCPRetainedString(v);
        }
    } @catch (NSException *e) {
        (void)e;
    }
    return orig_MGCopyAnswer ? orig_MGCopyAnswer(key) : NULL;
}

static CFTypeRef hk_IOReg(uint32_t entry, CFStringRef key, CFAllocatorRef alloc, uint32_t options) {
    @try {
        if (key && gCfg) {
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
            }
        }
    } @catch (NSException *e) {
        (void)e;
    }
    return orig_IOReg ? orig_IOReg(entry, key, alloc, options) : NULL;
}

static void DCPInstallCHooks(void) {
    void *mg = dlsym(RTLD_DEFAULT, "MGCopyAnswer");
    if (!mg) {
        void *h = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
        if (!h) h = dlopen("/System/Library/PrivateFrameworks/MobileGestalt.framework/MobileGestalt", RTLD_LAZY);
        if (h) mg = dlsym(h, "MGCopyAnswer");
    }
    if (mg) MSHookFunction(mg, (void *)hk_MGCopyAnswer, (void **)&orig_MGCopyAnswer);

    void *io = dlsym(RTLD_DEFAULT, "IORegistryEntryCreateCFProperty");
    if (!io) {
        void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY);
        if (h) io = dlsym(h, "IORegistryEntryCreateCFProperty");
    }
    if (io) MSHookFunction(io, (void *)hk_IOReg, (void **)&orig_IOReg);
}

// ---------------------------------------------
//  UIDevice
// ---------------------------------------------
%hook UIDevice

- (NSString *)name {
    @try {
        NSString *v = DCPStr(@"name");
        if (v.length) return v;
    } @catch (NSException *e) { (void)e; }
    return %orig;
}

- (NSString *)model {
    @try {
        NSString *v = DCPStr(@"model");
        if (v.length) return v;
    } @catch (NSException *e) { (void)e; }
    return %orig;
}

- (NSString *)systemVersion {
    @try {
        NSString *v = DCPStr(@"version");
        if (v.length) return v;
    } @catch (NSException *e) { (void)e; }
    return %orig;
}

- (NSUUID *)identifierForVendor {
    @try {
        NSString *s = DCPStr(@"idfv");
        if (s.length) {
            NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:s];
            if (uuid) return uuid;
        }
    } @catch (NSException *e) { (void)e; }
    return %orig;
}

- (float)batteryLevel {
    @try {
        if (DCPHas(@"battery")) {
            return (float)[(NSNumber *)gCfg[@"battery"] floatValue];
        }
    } @catch (NSException *e) { (void)e; }
    return %orig;
}

- (UIDeviceBatteryState)batteryState {
    @try {
        if (DCPHas(@"batteryState")) {
            return (UIDeviceBatteryState)[(NSNumber *)gCfg[@"batteryState"] integerValue];
        }
    } @catch (NSException *e) { (void)e; }
    return %orig;
}

%end

// ---------------------------------------------
//  ASIdentifierManager
// ---------------------------------------------
%hook ASIdentifierManager

- (NSUUID *)advertisingIdentifier {
    @try {
        NSString *s = DCPStr(@"idfa");
        if (s.length) {
            NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:s];
            if (uuid) return uuid;
        }
    } @catch (NSException *e) { (void)e; }
    return %orig;
}

%end

// ---------------------------------------------
//  CLLocationManager
// ---------------------------------------------
%hook CLLocationManager

- (CLLocation *)location {
    @try {
        if (DCPHas(@"lat") && DCPHas(@"lon")) {
            double lat = [(NSNumber *)gCfg[@"lat"] doubleValue];
            double lon = [(NSNumber *)gCfg[@"lon"] doubleValue];
            CLLocation *loc = [[CLLocation alloc] initWithLatitude:lat longitude:lon];
            if (loc) return loc;
        }
    } @catch (NSException *e) { (void)e; }
    return %orig;
}

%end

// ---------------------------------------------
//  CTCarrier
// ---------------------------------------------
%hook CTCarrier

- (NSString *)carrierName {
    @try {
        NSString *v = DCPStr(@"carrier");
        if (v.length) return v;
    } @catch (NSException *e) { (void)e; }
    return %orig;
}

%end

// ---------------------------------------------
//  ENTRY POINT
// ---------------------------------------------
%ctor {
    @try {
        gCfg = DCPLoadCfg();
        DCPInstallCHooks();
    } @catch (NSException *e) {
        (void)e;
    }
}
