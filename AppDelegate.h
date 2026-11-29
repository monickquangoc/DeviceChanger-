#import <UIKit/UIKit.h>

@interface AppDelegate : UIResponder <UIApplicationDelegate>

@property (nonatomic, strong) UIWindow *window;

// Được gọi khi nhận Darwin notification com.outcome.devicechanger.randomize
- (void)handleRandomizeNotification;

@end
