// DCPDaemon.m - DeviceChanger Pro root helper
// Runs as root via launchd. Listens for the wipe Darwin notification and
// deletes Shopee/Bee app data for real (app itself cannot when sandboxed).

#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>
#include <time.h>

extern char **environ;

static void DCPWipe(void) {
    const char *script =
        "for d in /var/mobile/Containers/Data/Application/*/; do "
        "meta=\"$d.com.apple.mobile_container_manager.metadata.plist\"; "
        "[ -f \"$meta\" ] || continue; "
        "if grep -qaE 'com\\.bee\\.ios|com\\.shopee\\.vn' \"$meta\" 2>/dev/null; then "
        "rm -rf \"$d/Library/Caches/\"* \"$d/Library/Preferences/\"* \"$d/Documents/\"* "
        "\"$d/tmp/\"* \"$d/Library/WebKit/\"* \"$d/Library/Cookies/\"* "
        "\"$d/Library/HTTPStorages/\"* \"$d/Library/Application Support/\"* "
        "\"$d/Library/Saved Application State/\"* 2>/dev/null; "
        "fi; done";

    const char *sh = "/var/jb/usr/bin/sh";
    if (access(sh, X_OK) != 0) sh = "/bin/sh";

    char *argv[] = { (char *)sh, (char *)"-c", (char *)script, NULL };
    pid_t pid = 0;
    if (posix_spawn(&pid, sh, NULL, NULL, argv, environ) == 0) {
        int status = 0;
        waitpid(pid, &status, 0);
    }

    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    NSString *stamp = [fmt stringFromDate:[NSDate date]];

    CFPreferencesSetValue(CFSTR("LastWipe"),
                          (__bridge CFPropertyListRef)stamp,
                          CFSTR("com.outcome.devicechangerpro"),
                          CFSTR("mobile"),
                          kCFPreferencesAnyHost);
    CFPreferencesAppSynchronize(CFSTR("com.outcome.devicechangerpro"));
}

static void DCPCallback(CFNotificationCenterRef center, void *observer,
                        CFStringRef name, const void *object, CFDictionaryRef info) {
    @autoreleasepool {
        DCPWipe();
    }
}


static void DCPRunTool(const char *path, char *const argv[]) {
    pid_t p = 0;
    if (posix_spawn(&p, path, NULL, NULL, argv, environ) == 0) {
        int st = 0;
        waitpid(p, &st, 0);
    }
}

static void DCPEnsureLockdownPatch(void) {
    const char *patched = "/var/jb/usr/libexec/lockdownd.patched";
    if (access(patched, R_OK) != 0) return;

    if (access("/usr/bin/mount", X_OK) == 0) {
        char *margv[] = { "/usr/bin/mount", "-o", "bind", (char *)patched,
                          "/usr/libexec/lockdownd", NULL };
        DCPRunTool("/usr/bin/mount", margv);
    }

    const char *lc = "/var/jb/usr/bin/launchctl";
    if (access(lc, X_OK) == 0) {
        char *kargv[] = { (char *)lc, "kickstart", "-k", "system/com.apple.lockdownd", NULL };
        DCPRunTool(lc, kargv);
    }
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        CFNotificationCenterRef center = CFNotificationCenterGetDarwinNotifyCenter();
        DCPEnsureLockdownPatch();

        CFNotificationCenterAddObserver(center, NULL, DCPCallback,
                                        CFSTR("com.outcome.devicechanger.wipe"),
                                        NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        CFRunLoopRun();
    }
    return 0;
}
