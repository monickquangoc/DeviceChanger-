// AppDelegate.m - DeviceChanger Pro 6.0
// UI setup + Darwin notification API for AutoTouch/Lua:
//   notify_post("com.outcome.devicechanger.randomize")

#import "AppDelegate.h"
#import "RootViewController.h"
#import <CoreFoundation/CoreFoundation.h>
#import <dispatch/dispatch.h>

static void DCPRandomizeCallback(CFNotificationCenterRef center,
                                 void *observer,
                                 CFStringRef name,
                                 const void *object,
                                 CFDictionaryRef userInfo) {
    AppDelegate *delegate = (__bridge AppDelegate *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [delegate handleRandomizeNotification];
    });
}

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application
didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];

    RootViewController *root = [[RootViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];

    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge void *)self,
                                    DCPRandomizeCallback,
                                    CFSTR("com.outcome.devicechanger.randomize"),
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    return YES;
}

- (void)handleRandomizeNotification {
    UIViewController *top = nil;
    if ([self.window.rootViewController isKindOfClass:[UINavigationController class]]) {
        top = [(UINavigationController *)self.window.rootViewController topViewController];
    }
    if ([top isKindOfClass:[RootViewController class]]) {
        RootViewController *root = (RootViewController *)top;
        [root randomizeAll];
        [[root tableView] reloadData];
    }
}

@end
