#import <UIKit/UIKit.h>

@interface RootViewController : UITableViewController

// Dùng cho AppDelegate (Darwin notification từ AutoTouch/Lua)
- (void)randomizeAll;

@end
