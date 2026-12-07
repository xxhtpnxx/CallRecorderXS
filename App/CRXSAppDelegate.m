#import "CRXSAppDelegate.h"
#import "CRXSListViewController.h"
#import "CRXSShared.h"
#import <LocalAuthentication/LocalAuthentication.h>

@interface CRXSAppDelegate ()
@property (nonatomic, strong) UIView *lockCover;
@property (nonatomic) BOOL unlocked;
@end

@implementation CRXSAppDelegate

- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    [NSFileManager.defaultManager createDirectoryAtPath:CRXS_REC_DIR withIntermediateDirectories:YES attributes:nil error:nil];
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[CRXSListViewController new]];
    self.window.rootViewController = nav;
    self.window.tintColor = UIColor.systemBlueColor;
    [self.window makeKeyAndVisible];
    return YES;
}

- (void)applicationDidEnterBackground:(UIApplication *)app {
    if (CRXSPrefBool(CRXSPrefs(), kAppLock, NO)) { self.unlocked = NO; [self showCover]; }
}

- (void)applicationDidBecomeActive:(UIApplication *)app {
    if (!CRXSPrefBool(CRXSPrefs(), kAppLock, NO) || self.unlocked) { [self hideCover]; return; }
    [self showCover];
    LAContext *ctx = [LAContext new];
    [ctx evaluatePolicy:LAPolicyDeviceOwnerAuthentication localizedReason:@"Mở khoá bản ghi âm"
                  reply:^(BOOL ok, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) { self.unlocked = YES; [self hideCover]; }
        });
    }];
}

- (void)showCover {
    if (self.lockCover) return;
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    v.frame = self.window.bounds;
    UIImageView *lock = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"lock.fill"]];
    lock.tintColor = UIColor.secondaryLabelColor;
    lock.frame = CGRectMake(0, 0, 60, 60);
    lock.contentMode = UIViewContentModeScaleAspectFit;
    lock.center = v.center;
    [v.contentView addSubview:lock];
    [self.window addSubview:v];
    self.lockCover = v;
}

- (void)hideCover { [self.lockCover removeFromSuperview]; self.lockCover = nil; }

@end
