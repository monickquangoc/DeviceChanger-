// AppDelegate.m — DeviceChanger Pro 3.0
//
// Ngoài việc dựng UI, còn nghe Darwin notification:
//   com.outcome.devicechanger.randomize
// để AutoTouch / script Lua bên ngoài có thể kích hoạt random mà không cần mở app.
// (từ Lua/AutoTouch: notify_post("com.outcome.devicechanger.randomize"))

#import "AppDelegate.h"
#import "RootViewController.h"
#import <CoreFoundation/CoreFoundation.h>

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

    // Darwin notification để AutoTouch/Lua gọi random từ bên ngoài
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)self,
                                    DCPRandomizeCallback,
                                    CFSTR("com.outcome.devicechanger.randomize"),
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)application {
    // Giữ observer chạy, không cần làm gì.
}

- (UINavigationController *)navController {
    if ([self.window.rootViewController isKindOfClass:[UINavigationController class]]) {
        return (UINavigationController *)self.window.rootViewController;
    }
    return nil;
}

- (void)handleRandomizeNotification {
    UIViewController *top = [self navController].topViewController;
    if ([top isKindOfClass:[RootViewController class]]) {
        RootViewController *root = (RootViewController *)top;
        [root randomizeAll];
        [[root tableView] reloadData];
    }
}

@end
