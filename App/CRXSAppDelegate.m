#import "CRXSAppDelegate.h"
#import "CRXSListViewController.h"
#import "CRXSPlayerViewController.h"
#import "CRXSShared.h"
#import <LocalAuthentication/LocalAuthentication.h>
#include <execinfo.h>
#include <signal.h>
#include <fcntl.h>
#include <unistd.h>

#define CRXS_APP_CRASH_LOG CRXS_ROOT_DIR @"/app-crash.log"
static int gCrashFD = -1;

static void CRXSWriteStr(const char *s) { if (gCrashFD >= 0) write(gCrashFD, s, strlen(s)); }

static void CRXSSignalHandler(int sig) {
    char buf[64];
    snprintf(buf, sizeof(buf), "\n=== SIGNAL %d ===\n", sig);
    CRXSWriteStr(buf);
    void *frames[64];
    int n = backtrace(frames, 64);
    if (gCrashFD >= 0) backtrace_symbols_fd(frames, n, gCrashFD);
    signal(sig, SIG_DFL);
    raise(sig);
}

static void CRXSExceptionHandler(NSException *e) {
    NSString *t = [NSString stringWithFormat:@"\n=== EXCEPTION %@ ===\n%@: %@\n%@\n", [NSDate date], e.name, e.reason,
                   [e.callStackSymbols componentsJoinedByString:@"\n"]];
    CRXSWriteStr(t.UTF8String);
}

static void CRXSInstallCrashLogger(void) {
    [NSFileManager.defaultManager createDirectoryAtPath:CRXS_ROOT_DIR withIntermediateDirectories:YES attributes:nil error:nil];
    gCrashFD = open(CRXS_APP_CRASH_LOG.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    NSString *hdr = [NSString stringWithFormat:@"\n--- mở app %@ (v%@) ---\n", [NSDate date],
                     NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"]];
    CRXSWriteStr(hdr.UTF8String);
    NSSetUncaughtExceptionHandler(&CRXSExceptionHandler);
    int sigs[] = { SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE };
    for (int i = 0; i < 6; i++) signal(sigs[i], CRXSSignalHandler);
}

void CRXSAppBreadcrumb(NSString *msg) {   // dấu vết thao tác gần nhất trước khi văng
    CRXSWriteStr([[NSString stringWithFormat:@"%@ %@\n", [NSDate date], msg] UTF8String]);
}

@interface CRXSAppDelegate ()
@property (nonatomic, strong) UIView *lockCover;
@property (nonatomic) BOOL unlocked;
@end

@implementation CRXSAppDelegate

- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    CRXSInstallCrashLogger();
    [NSFileManager.defaultManager createDirectoryAtPath:CRXS_REC_DIR withIntermediateDirectories:YES attributes:nil error:nil];
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[CRXSListViewController new]];
    self.window.rootViewController = nav;
    self.window.tintColor = UIColor.systemBlueColor;
    [self.window makeKeyAndVisible];
    return YES;
}

// crxs://record/<id> — mở thẳng bản ghi (từ Phone Magic)
- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary *)opts {
    if (![url.scheme isEqualToString:@"crxs"]) return NO;
    NSString *rid = url.lastPathComponent;
    for (NSDictionary *r in CRXSLoadIndex()) {
        if (![r[rID] isEqual:rid]) continue;
        UINavigationController *nav = (UINavigationController *)self.window.rootViewController;
        [nav dismissViewControllerAnimated:NO completion:nil];
        [nav popToRootViewControllerAnimated:NO];
        CRXSPlayerViewController *p = [CRXSPlayerViewController new];
        p.record = r;
        [nav pushViewController:p animated:YES];
        return YES;
    }
    return NO;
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
