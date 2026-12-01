#import <UIKit/UIKit.h>

@interface AppDelegate : UIResponder <UIApplicationDelegate>

@property (nonatomic, strong) UIWindow *window;

// Called when Darwin notification com.outcome.devicechanger.randomize is received
- (void)handleRandomizeNotification;

@end
