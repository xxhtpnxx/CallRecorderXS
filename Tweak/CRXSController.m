#import "CRXSController.h"
#import "CRXSShared.h"
#import <CallKit/CallKit.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "CRXSBackup.h"
#import <AudioToolbox/AudioToolbox.h>
#include <glob.h>
#include <spawn.h>
#include <sys/wait.h>
extern char **environ;
#include <sqlite3.h>
#import <Contacts/Contacts.h>
#include <math.h>
#include <float.h>
#import <Accelerate/Accelerate.h>
#define kChunk 4096

#define kTelephonyBundle @"com.apple.coretelephony"
#define kOutRate 24000.0
#define CRXSKindMicValue 0   // = CRXSKindMic trong CRXSCapture.h

static void CRXSRecPreviewCB(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u);

#pragma mark - Model

@interface CRXSCall : NSObject
@property (nonatomic, strong) NSUUID *uuid;
@property (nonatomic, copy)   NSString *number;
@property (nonatomic, copy)   NSString *name;
@property (nonatomic, copy)   NSString *bundleID;   // "telephony" hoặc bundle app VoIP
@property (nonatomic, assign) BOOL outgoing;
@property (nonatomic, assign) BOOL knownContact;
@property (nonatomic, assign) BOOL recording;
@property (nonatomic, assign) double startMs;
@property (nonatomic, copy)   NSString *voipID;
@end
@implementation CRXSCall @end

@interface CRXSRaw : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic) int kind;
@property (nonatomic) double tagMs, seconds, rms;
@property (nonatomic, strong) NSData *env;   // độ to (dB) mỗi 50ms — để nhận ra luồng trùng giọng
@property (nonatomic) double speechRms;      // độ to trung bình chỉ tính lúc đang nói
@property (nonatomic, copy) NSString *group; // pid + đối tượng audio + loại: các đoạn của cùng một luồng
@property (nonatomic, strong) NSArray<CRXSRaw *> *segments; // chỉ dùng cho luồng đã gộp
@property (nonatomic) double level;          // độ to chung của cả luồng (để tăng âm đều các đoạn)
@property (nonatomic) double level90;        // dB: phân vị 90 của khung 50ms có tiếng (> -50 dB)
@property (nonatomic) int voice;            // 0/1: thuộc giọng nào (kênh trái/phải); -1 chưa gán
@property (nonatomic) double voiceLevel;     // dB dùng để tính hệ số (chung cho các dải của cùng giọng); 0 = dùng level90
@property (nonatomic) double bright;         // độ sáng phổ: năng lượng sai phân / năng lượng (luồng chỉ có dải trầm ~0.02, giọng đủ dải ~0.2+)
@end
@implementation CRXSRaw
- (instancetype)init { if ((self = [super init])) _voice = -1; return self; }
@end

#pragma mark - Controller

@interface CRXSController () <CXCallObserverDelegate>
@property (nonatomic, strong) CXCallObserver *observer;
@property (nonatomic, strong) NSMutableDictionary<NSUUID *, CRXSCall *> *calls;
@property (nonatomic, strong) dispatch_queue_t work;
@property (nonatomic, strong) dispatch_source_t retentionTimer;
@property (nonatomic, strong) UIWindow *recWindow;
@property (nonatomic, strong) UILabel *recLabel;
@property (nonatomic, strong) UIView *recDot;
@property (nonatomic, strong) NSTimer *recTimer;
@property (nonatomic) double recStartMs;
@property (nonatomic) BOOL recIslandMode;
@property (nonatomic, strong) UIView *recPill;
@property (nonatomic) NSInteger recStyle;
@property (nonatomic) BOOL recForCall;
@property (nonatomic) NSUInteger recPreviewToken;
@property (nonatomic, strong) UIWindow *shareWindow;
@end

@implementation CRXSController

+ (instancetype)shared {
    static CRXSController *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [CRXSController new]; });
    return s;
}

#pragma mark - Tự nạp lại tweak vào dịch vụ âm thanh sau khi khởi động lại / jailbreak lại

static _Atomic int gAliveMS, gAliveAMX;
static void CRXSAliveCB(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) {
    if (CFStringHasSuffix(n, CFSTR("mediaserverd"))) gAliveMS = 1; else gAliveAMX = 1;
}

static void CRXSKillDaemon(const char *name) {
    const char *paths[] = { "/var/jb/usr/bin/killall", "/usr/bin/killall" };
    for (int i = 0; i < 2; i++) {
        if (access(paths[i], X_OK) != 0) continue;
        pid_t pid; const char *argv[] = { "killall", "-9", name, NULL };
        if (posix_spawn(&pid, paths[i], NULL, NULL, (char **)argv, environ) == 0) {
            int st; waitpid(pid, &st, 0);
            CRXSLog(@"khởi động lại %s để nạp tweak", name);
            return;
        }
    }
}

// Dịch vụ âm thanh có thể khởi động trước khi tweak được nạp (máy sập nguồn, jailbreak lại):
// khi đó không ghi được cuộc gọi SIM. Hỏi thử; ai không trả lời thì khởi động lại (chỉ khi không có cuộc gọi).
- (void)checkDaemonsAttempt:(int)attempt {
    gAliveMS = gAliveAMX = 0;
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR("com.htpn.crxs.ping"), NULL, NULL, true);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        BOOL ms = gAliveMS, amx = gAliveAMX;
        CRXSLog(@"kiểm tra dịch vụ âm thanh: mediaserverd %@, audiomxd %@", ms ? @"đã nạp" : @"CHƯA nạp", amx ? @"đã nạp" : @"CHƯA nạp");
        if (ms && amx) return;
        if (self.observer.calls.count) {   // đang gọi: để sau
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self checkDaemonsAttempt:attempt]; });
            return;
        }
        if (attempt >= 2) { CRXSLog(@"dịch vụ âm thanh vẫn chưa trả lời sau 2 lần, bỏ qua"); return; }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            if (!ms) CRXSKillDaemon("mediaserverd");
            if (!amx) CRXSKillDaemon("audiomxd");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self checkDaemonsAttempt:attempt + 1]; });
        });
    });
}

- (void)start {
    self.calls = [NSMutableDictionary dictionary];
    self.work = dispatch_queue_create("com.htpn.crxs.mixer", DISPATCH_QUEUE_SERIAL);
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *d in @[CRXS_REC_DIR, CRXS_RAW_DIR, CRXS_ROOT_DIR @"/tmp"])
        [fm createDirectoryAtPath:d withIntermediateDirectories:YES
                       attributes:@{NSFilePosixPermissions: @0777} error:nil];

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, CRXSShareCB,
                                    CFSTR(CRXS_N_SHARE), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, CRXSRecPreviewCB,
                                    CFSTR(CRXS_N_RECPREVIEW), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    dispatch_async(dispatch_get_main_queue(), ^{
        self.observer = [CXCallObserver new];
        [self.observer setDelegate:self queue:dispatch_get_main_queue()];
        CRXSLog(@"SpringBoard controller sẵn sàng");
    });
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, CRXSAliveCB, CFSTR("com.htpn.crxs.alive.mediaserverd"),
                                    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, CRXSAliveCB, CFSTR("com.htpn.crxs.alive.audiomxd"),
                                    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self checkDaemonsAttempt:0]; });
    // Đồng bộ filter với danh sách nguồn (gói cập nhật có thể ghi đè file filter)
    CRXSWriteFilter(CRXSSources(CRXSPrefs()));
    // Dọn dẹp định kỳ khi SpringBoard khởi động
    dispatch_async(self.work, ^{ [self applyRetention]; });
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self.work);
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 6 * 3600 * NSEC_PER_SEC), 6 * 3600 * NSEC_PER_SEC, 60 * NSEC_PER_SEC);
    dispatch_source_set_event_handler(t, ^{ [self applyRetention]; });
    dispatch_resume(t);
    self.retentionTimer = t;
}

#pragma mark - Chấm REC đỏ khi đang ghi

// Tạo cửa sổ REC (một lần), vị trí/kiểu do layoutRecBadge quyết định theo cài đặt
- (void)ensureRecWindow {
    if (self.recWindow) return;
    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)sc; break; }
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    w.frame = UIScreen.mainScreen.bounds;
    w.windowLevel = UIWindowLevelStatusBar + 100;     // trên màn hình cuộc gọi
    w.userInteractionEnabled = NO;                    // không chặn chạm
    w.backgroundColor = UIColor.clearColor;
    SEL secure = NSSelectorFromString(@"_setSecure:");
    if ([w respondsToSelector:secure]) ((void (*)(id, SEL, BOOL))objc_msgSend)(w, secure, YES); // hiện cả trên màn hình khoá
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    vc.view.userInteractionEnabled = NO;
    w.rootViewController = vc;
    UIView *pill = [UIView new];
    UIView *dot = [UIView new];
    dot.backgroundColor = UIColor.systemRedColor;
    UILabel *l = [UILabel new];
    [pill addSubview:dot];
    [pill addSubview:l];
    [vc.view addSubview:pill];
    w.hidden = NO;
    self.recWindow = w; self.recLabel = l; self.recDot = dot; self.recPill = pill;

    __weak typeof(self) ws = self;
    self.recTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
        double sec = ([NSDate date].timeIntervalSince1970 * 1000 - ws.recStartMs) / 1000.0;
        int s = MAX(0, (int)sec);
        NSString *tm = s >= 3600 ? [NSString stringWithFormat:@"%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60]
                                 : [NSString stringWithFormat:@"%02d:%02d", s / 60, s % 60];
        if (ws.recStyle == 0) ws.recLabel.text = tm;
        else if (ws.recStyle == 1) ws.recLabel.text = [@"REC " stringByAppendingString:tm];
        ws.recDot.alpha = ws.recDot.alpha > 0.5 ? 0.25 : 1.0;   // nhấp nháy
    }];
}

- (void)layoutRecBadge {
    UIView *pill = self.recPill; UIView *dot = self.recDot; UILabel *l = self.recLabel;
    if (!pill) return;
    NSDictionary *p = CRXSPrefs();
    CGFloat W = UIScreen.mainScreen.bounds.size.width;
    CGFloat safeTop = self.recWindow.safeAreaInsets.top;
    if (safeTop <= 0) safeTop = UIApplication.sharedApplication.windows.firstObject.safeAreaInsets.top;
    BOOL hasIsland = safeTop >= 51;            // iPhone 14 Pro / Pro Max trở lên
    NSInteger style = CRXSPrefInt(p, kRecBadgeStyle, 0);
    if (style == 0 && !hasIsland) style = 1;
    self.recStyle = style;
    self.recIslandMode = style == 0;
    CGFloat offY = CRXSPrefInt(p, kRecOffsetY, 0);
    NSInteger align = CRXSPrefInt(p, kRecAlign, 1);
    CGFloat scale = MAX(70, MIN(150, CRXSPrefInt(p, kRecScale, 100))) / 100.0;
    pill.transform = CGAffineTransformIdentity;
    pill.alpha = MAX(30, MIN(100, CRXSPrefInt(p, kRecAlpha, 100))) / 100.0;
    pill.layer.borderWidth = 0;
    l.hidden = NO;

    if (style == 0) {
        // Khối đen ôm cân 2 bên Dynamic Island (đảo 126 x 37.33pt, cách đỉnh 11.33pt):
        // giờ ghi bên trái, chấm đỏ bên phải
        const CGFloat islandW = 126, islandH = 37.33, islandY = 11.33;
        l.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightSemibold];
        l.textColor = [UIColor colorWithRed:1 green:0.27 blue:0.23 alpha:1];
        l.textAlignment = NSTextAlignmentCenter;
        l.text = @"00:00";
        [l sizeToFit];
        CGFloat labelW = ceil(l.bounds.size.width);
        l.adjustsFontSizeToFitWidth = YES;
        l.minimumScaleFactor = 0.7;
        CGFloat ext = MAX(40, labelW + 14);
        CGFloat pw = islandW + 2 * ext;
        pill.frame = CGRectMake(round((W - pw) / 2), islandY, pw, islandH);
        pill.backgroundColor = UIColor.blackColor;
        pill.layer.cornerRadius = islandH / 2;
        pill.layer.cornerCurve = kCACornerCurveContinuous;
        dot.layer.cornerRadius = 5;
        l.frame = CGRectMake((ext - labelW) / 2 + 4, (islandH - l.bounds.size.height) / 2, labelW, l.bounds.size.height);
        dot.frame = CGRectMake(ext + islandW + (ext - 10) / 2 - 4, (islandH - 10) / 2, 10, 10);
        return;   // kiểu gắn đảo không dời/thu phóng
    }

    CGRect f;
    if (style == 1) {
        // Viên REC có đồng hồ
        pill.backgroundColor = [UIColor colorWithWhite:0 alpha:0.72];
        pill.layer.cornerRadius = 12;
        pill.layer.borderWidth = 1;
        pill.layer.borderColor = [UIColor colorWithRed:1 green:0.25 blue:0.25 alpha:0.9].CGColor;
        l.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightBold];
        l.textColor = UIColor.whiteColor;
        l.text = @"REC 00:00";
        [l sizeToFit];
        CGFloat pw = 9 + 9 + 6 + l.bounds.size.width + 14;
        f = CGRectMake(0, 0, pw, 24);
        dot.frame = CGRectMake(9, 7.5, 9, 9);
        dot.layer.cornerRadius = 4.5;
        l.frame = CGRectMake(24, (24 - l.bounds.size.height) / 2, l.bounds.size.width + 6, l.bounds.size.height);
    } else {
        // Chỉ chấm đỏ nhấp nháy (gọn nhất, khó đè lên thứ khác)
        pill.backgroundColor = UIColor.clearColor;
        l.hidden = YES;
        f = CGRectMake(0, 0, 12, 12);
        dot.frame = CGRectMake(1, 1, 10, 10);
        dot.layer.cornerRadius = 5;
        dot.layer.borderWidth = 1;
        dot.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.6].CGColor;
    }
    CGFloat baseY = (hasIsland ? 52 : MAX(safeTop, 20)) + 4;
    CGFloat x = align == 0 ? 16 : (align == 2 ? W - f.size.width - 16 : (W - f.size.width) / 2);
    CGFloat H = UIScreen.mainScreen.bounds.size.height;
    CGFloat y = MAX(2, MIN(H - f.size.height - 4, baseY + offY));
    pill.frame = CGRectMake(round(x), round(y), f.size.width, f.size.height);
    pill.transform = CGAffineTransformMakeScale(scale, scale);
}

- (void)showRecBadge:(double)startMs {
    if (!CRXSPrefBool(CRXSPrefs(), kRecBadge, YES)) return;
    self.recForCall = YES;
    self.recStartMs = startMs;
    [self ensureRecWindow];
    self.recWindow.hidden = NO;
    [self layoutRecBadge];
}

- (void)hideRecBadge {
    self.recForCall = NO;
    [self.recTimer invalidate]; self.recTimer = nil;
    self.recWindow.hidden = YES;
    self.recWindow = nil; self.recLabel = nil; self.recDot = nil; self.recPill = nil;
}

// Xem thử vị trí từ app: hiện 4 giây (nếu đang ghi thật thì chỉ cập nhật vị trí)
static void CRXSRecPreviewCB(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) {
    dispatch_async(dispatch_get_main_queue(), ^{ [[CRXSController shared] previewRecBadge]; });
}

- (void)previewRecBadge {
    if (!self.recForCall) {
        if (!self.recWindow) self.recStartMs = [NSDate date].timeIntervalSince1970 * 1000;
        [self ensureRecWindow];
        self.recWindow.hidden = NO;
    }
    [self layoutRecBadge];
    NSUInteger token = ++self.recPreviewToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 4 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (token == self.recPreviewToken && !self.recForCall) [self hideRecBadge];
    });
}

#pragma mark - Bảng chia sẻ chạy trong SpringBoard (app tự mở bị văng trong MobileIcons)

static void CRXSShareCB(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef u) {
    dispatch_async(dispatch_get_main_queue(), ^{ [[CRXSController shared] presentShareFromRequest]; });
}

- (void)presentShareFromRequest {
    NSDictionary *req = [NSDictionary dictionaryWithContentsOfFile:CRXS_SHARE_REQ];
    [NSFileManager.defaultManager removeItemAtPath:CRXS_SHARE_REQ error:nil];
    NSString *path = req[@"path"];
    if (!path.length || ![NSFileManager.defaultManager fileExistsAtPath:path]) { CRXSLog(@"share: không có file"); return; }
    if (self.shareWindow) return;   // đang mở rồi

    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)sc; break; }
    UIWindow *w = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    w.frame = UIScreen.mainScreen.bounds;
    w.windowLevel = UIWindowLevelAlert + 10;
    w.backgroundColor = UIColor.clearColor;
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.clearColor;
    w.rootViewController = vc;
    w.hidden = NO;
    [w makeKeyAndVisible];
    self.shareWindow = w;

    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]]
                                                                     applicationActivities:nil];
    av.popoverPresentationController.sourceView = vc.view;
    av.popoverPresentationController.sourceRect = CGRectMake(vc.view.bounds.size.width / 2, vc.view.bounds.size.height - 40, 1, 1);
    __weak typeof(self) ws = self;
    av.completionWithItemsHandler = ^(UIActivityType t, BOOL done, NSArray *items, NSError *e) {
        CRXSLog(@"share: %@ %@", t ?: @"huỷ", done ? @"xong" : @"");
        ws.shareWindow.hidden = YES;
        ws.shareWindow = nil;
    };
    [vc presentViewController:av animated:YES completion:nil];
}

#pragma mark - Lấy thông tin cuộc gọi

static id CRXSValue(id obj, NSString *key) {
    @try { return [obj valueForKey:key]; } @catch (__unused id e) { return nil; }
}

- (BOOL)fillInfo:(CRXSCall *)c {
    Class TUCallCenter = NSClassFromString(@"TUCallCenter");
    id center = [TUCallCenter respondsToSelector:@selector(sharedInstance)]
                    ? [TUCallCenter performSelector:@selector(sharedInstance)] : nil;
    NSArray *tuCalls = CRXSValue(center, @"currentCalls");
    if (!tuCalls.count) tuCalls = CRXSValue(center, @"currentAudioAndVideoCalls");
    NSString *want = c.uuid.UUIDString;
    id match = nil;
    for (id tu in tuCalls) {
        for (NSString *k in @[@"callUUID", @"uniqueProxyIdentifier", @"uniqueProxyIdentifierUUID"]) {
            id v = CRXSValue(tu, k);
            NSString *str = [v isKindOfClass:NSUUID.class] ? [v UUIDString] : v;
            if ([str isKindOfClass:NSString.class] && [str caseInsensitiveCompare:want] == NSOrderedSame) match = tu;
        }
    }
    if (!match && tuCalls.count == 1) match = tuCalls.firstObject;   // chỉ có 1 cuộc gọi: chắc chắn là nó
    if (!match) CRXSLog(@"không khớp TUCall cho %@ (%lu cuộc)", want, (unsigned long)tuCalls.count);
    for (id tu in match ? @[match] : @[]) {

        id provider = CRXSValue(tu, @"provider");
        NSString *pb = CRXSValue(provider, @"bundleIdentifier");
        BOOL tel = [CRXSValue(provider, @"isTelephonyProvider") boolValue] || [pb isEqualToString:kTelephonyBundle];
        if (!pb.length) tel = YES;   // không rõ provider -> coi là cuộc gọi SIM
        c.bundleID = tel ? @"telephony" : pb;

        c.number = CRXSValue(CRXSValue(tu, @"handle"), @"value") ?: @"";
        if (!c.number.length) c.number = CRXSValue(tu, @"destinationID") ?: @"";
        NSString *dn = CRXSValue(tu, @"displayName");
        c.name = dn.length ? dn : c.number;
        c.outgoing = [CRXSValue(tu, @"isOutgoing") boolValue];

        NSString *contactID = CRXSValue(tu, @"contactIdentifier");
        if (tel) {
            NSString *a = CRXSDigits(c.name), *b = CRXSDigits(c.number);
            c.knownContact = contactID.length > 0 || (c.name.length && ![a isEqualToString:b] && a.length < 3);
        } else {
            c.knownContact = YES; // VoIP: người gọi luôn là bạn bè/danh bạ trong app
        }
        return YES;
    }
    return NO;
}

#pragma mark - Bổ sung số/tên từ Lịch sử cuộc gọi & Danh bạ

- (void)fillFromHistory:(CRXSCall *)c {
    sqlite3 *db = NULL;
    const char *path = "/var/mobile/Library/CallHistoryDB/CallHistory.storedata";
    if (sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK) { if (db) sqlite3_close(db); return; }
    double ref = c.startMs / 1000.0 - 978307200.0; // Core Data dùng mốc 2001
    const char *sql = "SELECT ZADDRESS, ZNAME, ZORIGINATED FROM ZCALLRECORD "
                      "WHERE ZDATE BETWEEN ?1 - 240 AND ?1 + 30 ORDER BY ABS(ZDATE - ?1) LIMIT 1";
    sqlite3_stmt *st = NULL;
    if (sqlite3_prepare_v2(db, sql, -1, &st, NULL) == SQLITE_OK) {
        sqlite3_bind_double(st, 1, ref);
        if (sqlite3_step(st) == SQLITE_ROW) {
            const char *addr = (const char *)sqlite3_column_text(st, 0);
            const char *name = (const char *)sqlite3_column_text(st, 1);
            if (addr && !c.number.length) c.number = @(addr);
            if (name && *name && (!c.name.length || [c.name isEqualToString:c.number])) c.name = @(name);
            if (sqlite3_column_type(st, 2) != SQLITE_NULL) c.outgoing = sqlite3_column_int(st, 2) != 0;
            CRXSLog(@"lịch sử cuộc gọi: %@ %@", c.number, c.name);
        }
        sqlite3_finalize(st);
    }
    sqlite3_close(db);
}

- (void)fillFromContacts:(CRXSCall *)c {
    if (CRXSDigits(c.number).length < 3) return;
    if (c.name.length && ![CRXSDigits(c.name) isEqualToString:CRXSDigits(c.number)]) return;
    @try {
        CNPhoneNumber *pn = [CNPhoneNumber phoneNumberWithStringValue:c.number];
        NSArray *keys = @[[CNContactFormatter descriptorForRequiredKeysForStyle:CNContactFormatterStyleFullName]];
        NSArray *cs = [[CNContactStore new] unifiedContactsMatchingPredicate:[CNContact predicateForContactsMatchingPhoneNumber:pn]
                                                                keysToFetch:keys error:nil];
        NSString *n = cs.count ? [CNContactFormatter stringFromContact:cs.firstObject style:CNContactFormatterStyleFullName] : nil;
        if (n.length) { c.name = n; c.knownContact = YES; }
    } @catch (__unused id e) {}
}

// VoIP (Zalo…): handle là ID nội bộ -> tìm số qua số đã gắn tay hoặc danh bạ theo tên
- (void)resolveVoipNumber:(CRXSCall *)c {
    if ([c.bundleID isEqualToString:@"telephony"] || CRXSLooksLikePhone(c.number)) return;
    c.voipID = c.number;
    c.number = @"";
    NSDictionary *map = CRXSPrefs()[kVoipNumbers];
    NSString *byID = c.voipID.length ? map[[NSString stringWithFormat:@"%@|%@", c.bundleID, c.voipID]] : nil;
    NSString *byName = c.name.length ? map[[NSString stringWithFormat:@"%@|%@", c.bundleID, c.name]] : nil;
    if (byID.length || byName.length) { c.number = byID.length ? byID : byName; return; }
    if (!c.name.length) return;
    @try {
        NSArray *keys = @[CNContactPhoneNumbersKey];
        NSArray *cs = [[CNContactStore new] unifiedContactsMatchingPredicate:[CNContact predicateForContactsMatchingName:c.name]
                                                                keysToFetch:keys error:nil];
        CNLabeledValue *lv = [cs.firstObject phoneNumbers].firstObject;
        NSString *num = [lv.value stringValue];
        if (num.length) { c.number = num; CRXSLog(@"VoIP %@ -> %@ (danh bạ)", c.name, num); }
    } @catch (__unused id e) {}
}

#pragma mark - Luật ghi thông minh

- (BOOL)shouldRecord:(CRXSCall *)c reason:(NSString **)why {
    NSDictionary *p = CRXSPrefs();
    if (!CRXSPrefBool(p, kEnabled, YES)) { *why = @"tắt"; return NO; }

    BOOL tel = [c.bundleID isEqualToString:@"telephony"];
    BOOL srcOn = CRXSSourceEnabled(p, c.bundleID);
    if (!srcOn) { *why = @"nguồn bị tắt"; return NO; }

    if (CRXSNumberMatchesList(c.number, p[kWhitelist]) || CRXSNumberMatchesList(c.name, p[kWhitelist])) {
        *why = @"whitelist"; return YES;
    }
    if (CRXSNumberMatchesList(c.number, p[kBlacklist]) || CRXSNumberMatchesList(c.name, p[kBlacklist])) {
        *why = @"blacklist"; return NO;
    }
    NSString *digits = CRXSDigits(c.number);
    if (tel && CRXSPrefBool(p, kSkipShort, YES) && digits.length > 0 && digits.length <= 5) {
        *why = @"số tổng đài ngắn"; return NO;
    }
    NSInteger mode = CRXSPrefInt(p, kMode, 0);
    if (mode == 1 && c.knownContact)  { *why = @"chỉ ghi số lạ"; return NO; }
    if (mode == 2 && !c.knownContact) { *why = @"chỉ ghi danh bạ"; return NO; }
    *why = @"ok";
    return YES;
}

#pragma mark - CXCallObserverDelegate

- (void)callObserver:(CXCallObserver *)observer callChanged:(CXCall *)call {
    CRXSCall *c = self.calls[call.UUID];

    if (call.hasEnded) {
        if (c) {
            [self.calls removeObjectForKey:call.UUID];
            if (c.recording) [self finishCall:c];
        }
        return;
    }
    if (!call.hasConnected || c) return;

    c = [CRXSCall new];
    c.uuid = call.UUID;
    c.outgoing = call.isOutgoing;
    self.calls[call.UUID] = c;
    [self beginCall:c attempt:0];
}

- (void)beginCall:(CRXSCall *)c attempt:(int)attempt {
    if (!self.calls[c.uuid]) return; // đã cúp máy
    if (![self fillInfo:c] && attempt < 3) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [self beginCall:c attempt:attempt + 1];
        });
        return;
    }
    if (!c.bundleID) c.bundleID = @"telephony";
    [self fillFromContacts:c];

    // Đã có cuộc khác đang ghi (gọi chờ) -> bản ghi đang chạy sẽ bao luôn
    for (CRXSCall *o in self.calls.allValues) if (o.recording) return;

    NSString *why = nil;
    if (![self shouldRecord:c reason:&why]) {
        CRXSLog(@"bỏ qua %@ (%@): %@", c.name, c.bundleID, why);
        return;
    }
    c.recording = YES;
    c.startMs = [NSDate date].timeIntervalSince1970 * 1000.0;
    NSString *n = [c.bundleID isEqualToString:@"telephony"]
                      ? @CRXS_N_START_TEL
                      : [@CRXS_N_START_APP stringByAppendingString:c.bundleID];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)n, NULL, NULL, YES);
    CRXSLog(@"GHI %@ <%@> nguồn %@ (%@)", c.name, c.number, c.bundleID, why);
    [self showRecBadge:c.startMs];
}

- (void)finishCall:(CRXSCall *)c {
    [self hideRecBadge];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR(CRXS_N_STOP), NULL, NULL, YES);
    double endMs = [NSDate date].timeIntervalSince1970 * 1000.0;
    // Chờ tiến trình bắt âm thanh đóng file
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), self.work, ^{
        @autoreleasepool { [self assemble:c endMs:endMs]; }
    });
}

#pragma mark - Tìm file thô

- (NSArray<NSString *> *)rawDirsFor:(CRXSCall *)c {
    NSMutableArray *dirs = [NSMutableArray arrayWithObjects:CRXS_ROOT_DIR @"/tmp", @"/var/tmp/crxs", nil];
    glob_t g;
    if (glob("/private/var/folders/*/*/T/crxs", 0, NULL, &g) == 0) {
        for (size_t i = 0; i < g.gl_pathc; i++) {
            BOOL isDir = NO;
            NSString *d = @(g.gl_pathv[i]);
            if ([NSFileManager.defaultManager fileExistsAtPath:d isDirectory:&isDir] && isDir) [dirs addObject:d];
        }
        globfree(&g);
    }
    if (![c.bundleID isEqualToString:@"telephony"]) {
        Class LSAP = NSClassFromString(@"LSApplicationProxy");
        id proxy = [LSAP respondsToSelector:@selector(applicationProxyForIdentifier:)]
                       ? [LSAP performSelector:@selector(applicationProxyForIdentifier:) withObject:c.bundleID] : nil;
        NSURL *data = CRXSValue(proxy, @"dataContainerURL");
        if (data) [dirs addObject:[data.path stringByAppendingPathComponent:@"tmp/crxs"]];
    }
    return dirs;
}

- (NSArray<CRXSRaw *> *)collectRaw:(CRXSCall *)c endMs:(double)endMs {
    NSMutableArray *out = [NSMutableArray array];
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *dir in [self rawDirsFor:c]) {
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            if (![f hasPrefix:CRXS_RAW_PREFIX] || ![f hasSuffix:@".caf"]) continue;
            // crxs_<tagMs>_<pid>_<idx>_k<kind>.caf
            NSArray *parts = [[f stringByDeletingPathExtension] componentsSeparatedByString:@"_"];
            if (parts.count < 5) continue;
            double tag = [parts[1] doubleValue];
            NSString *full = [dir stringByAppendingPathComponent:f];
            if (tag < c.startMs - 5000 || tag > endMs) {
                // file mồ côi quá 1 ngày thì xoá
                NSDate *m = [fm attributesOfItemAtPath:full error:nil].fileModificationDate;
                if (m && -m.timeIntervalSinceNow > 86400) [fm removeItemAtPath:full error:nil];
                continue;
            }
            CRXSRaw *r = [CRXSRaw new];
            r.path = full;
            r.tagMs = tag;
            r.kind = [[parts.lastObject substringFromIndex:1] intValue];
            // crxs_<ms>_<pid>_<idx>_s<obj>_k<kind>.caf (mới) hoặc crxs_<ms>_<pid>_<idx>_k<kind>.caf (cũ)
            NSString *sid = parts.count >= 6 && [parts[parts.count - 2] hasPrefix:@"s"] ? parts[parts.count - 2] : parts[3];
            r.group = [NSString stringWithFormat:@"%@_%@_k%d", parts[2], sid, r.kind];
            [self analyze:r];
            [out addObject:r];
        }
    }
    return out;
}

// Đo độ dài & độ lớn (RMS) của một luồng
- (void)analyze:(CRXSRaw *)r {
    ExtAudioFileRef f = NULL;
    if (ExtAudioFileOpenURL((__bridge CFURLRef)[NSURL fileURLWithPath:r.path], &f) != noErr) return;
    AudioStreamBasicDescription cf = [self floatMono:8000];
    ExtAudioFileSetProperty(f, kExtAudioFileProperty_ClientDataFormat, sizeof(cf), &cf);
    const UInt32 N = kChunk;
    float buf[kChunk];
    double sum = 0; UInt64 total = 0;
    NSMutableData *env = [NSMutableData data];
    double fs = 0; int fn = 0;                       // khung 50ms = 400 mẫu ở 8kHz
    double dsum = 0, prevS = 0;                      // năng lượng sai phân -> độ sáng phổ
    while (1) {
        AudioBufferList abl = { 1, { { 1, (UInt32)(N * sizeof(float)), buf } } };
        UInt32 frames = N;
        if (ExtAudioFileRead(f, &frames, &abl) != noErr || frames == 0) break;
        for (UInt32 i = 0; i < frames; i++) {
            double v = buf[i] * buf[i];
            sum += v; fs += v;
            double dd = buf[i] - prevS; dsum += dd * dd; prevS = buf[i];
            if (++fn == 400) {
                float db = (float)(10 * log10(fs / 400 + 1e-10));
                [env appendBytes:&db length:sizeof(db)];
                fs = 0; fn = 0;
            }
        }
        total += frames;
    }
    ExtAudioFileDispose(f);
    r.env = env;
    r.seconds = total / 8000.0;
    r.rms = total ? sqrt(sum / total) : 0;
    // Độ to lúc đang nói: các khung trong khoảng 35dB dưới khung to nhất và > -55dB
    const float *e = env.bytes; long ne = (long)(env.length / sizeof(float));
    float mx = -200; for (long i = 0; i < ne; i++) mx = fmaxf(mx, e[i]);
    double ps = 0; long pn = 0;
    for (long i = 0; i < ne; i++) if (e[i] > -55 && e[i] > mx - 35) { ps += pow(10, e[i] / 10); pn++; }
    r.speechRms = pn ? sqrt(ps / pn) : r.rms;
    r.level90 = CRXSLevel90(e, ne);
    r.bright = sum > 0 ? dsum / sum : 0;
}

- (AudioStreamBasicDescription)floatMono:(double)rate {
    AudioStreamBasicDescription d = {0};
    d.mSampleRate = rate;
    d.mFormatID = kAudioFormatLinearPCM;
    d.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked;
    d.mChannelsPerFrame = 1;
    d.mBitsPerChannel = 32;
    d.mBytesPerFrame = d.mBytesPerPacket = 4;
    d.mFramesPerPacket = 1;
    return d;
}

// Phân vị 90 của các khung có tiếng (> -50 dB) — ước lượng độ to giọng nói, không bị kéo bởi đoạn im/vọng
static double CRXSLevel90(const float *e, long ne) {
    NSMutableArray *v = [NSMutableArray array];
    for (long i = 0; i < ne; i++) if (e[i] > -50) [v addObject:@(e[i])];
    if (v.count < 5) return -30;
    [v sortUsingSelector:@selector(compare:)];
    return [v[(NSUInteger)(v.count * 0.9)] doubleValue];
}

#pragma mark - Chọn luồng thông minh

// Pearson trên dB của khung có tiếng; > 0.6 nghĩa là cùng một giọng (bản sao / tiếng vọng)
static double CRXSEnvCorr(CRXSRaw *a, CRXSRaw *b) {
    const float *ea = a.env.bytes, *eb = b.env.bytes;
    long na = (long)(a.env.length / sizeof(float)), nb = (long)(b.env.length / sizeof(float));
    long shift = lround((b.tagMs - a.tagMs) / 50.0);   // b bắt đầu muộn hơn a bao nhiêu khung
    double best = -1;
    for (long d = shift - 4; d <= shift + 4; d++) {       // dò lệch ±200ms
        double sa = 0, sb = 0, saa = 0, sbb = 0, sab = 0; long n = 0;
        for (long i = 0; i < na; i++) {
            long j = i - d;
            if (j < 0 || j >= nb) continue;
            if (ea[i] < -60 && eb[j] < -60) continue;      // bỏ đoạn cả hai đều im
            sa += ea[i]; sb += eb[j]; saa += ea[i] * ea[i]; sbb += eb[j] * eb[j]; sab += ea[i] * eb[j]; n++;
        }
        if (n < 20) continue;
        double cov = sab / n - (sa / n) * (sb / n);
        double va = saa / n - (sa / n) * (sa / n), vb = sbb / n - (sb / n) * (sb / n);
        if (va <= 0 || vb <= 0) continue;
        best = fmax(best, cov / sqrt(va * vb));
    }
    return best;
}

// Gộp các đoạn của cùng một luồng (luồng ngừng >1.5s rồi chạy lại sẽ thành nhiều file)
- (NSArray<CRXSRaw *> *)mergeGroups:(NSArray<CRXSRaw *> *)all {
    NSMutableDictionary<NSString *, NSMutableArray *> *byGroup = [NSMutableDictionary dictionary];
    for (CRXSRaw *r in all) {
        NSString *g = r.group ?: r.path;
        if (!byGroup[g]) byGroup[g] = [NSMutableArray array];
        [byGroup[g] addObject:r];
    }
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *g in byGroup) {
        NSArray *segs = [byGroup[g] sortedArrayUsingComparator:^NSComparisonResult(CRXSRaw *a, CRXSRaw *b) {
            return a.tagMs < b.tagMs ? NSOrderedAscending : (a.tagMs > b.tagMs ? NSOrderedDescending : NSOrderedSame);
        }];
        CRXSRaw *m = [CRXSRaw new];
        CRXSRaw *first = segs.firstObject;
        m.kind = first.kind; m.group = g; m.tagMs = first.tagMs; m.path = first.path; m.segments = segs;
        double sq = 0, ssq = 0, sec = 0, bsum = 0;
        // Đường bao dB liền mạch theo thời gian thật; khoảng trống = im lặng
        NSMutableData *env = [NSMutableData data];
        for (CRXSRaw *r in segs) {
            sec += r.seconds; sq += r.rms * r.rms * r.seconds; ssq += r.speechRms * r.speechRms * r.seconds;
            bsum += r.bright * r.seconds;
            long at = lround((r.tagMs - m.tagMs) / 50.0);
            long have = (long)(env.length / sizeof(float));
            float quiet = -100;
            for (long i = have; i < at; i++) [env appendBytes:&quiet length:sizeof(float)];
            long ne = (long)(r.env.length / sizeof(float));
            const float *e = r.env.bytes;
            have = (long)(env.length / sizeof(float));
            float *dst = env.mutableBytes;
            for (long i = 0; i < ne; i++) {
                if (at + i < have) dst[at + i] = fmaxf(dst[at + i], e[i]);
                else { [env appendBytes:&e[i] length:sizeof(float)]; dst = env.mutableBytes; have++; }
            }
        }
        m.seconds = sec;
        m.rms = sec > 0 ? sqrt(sq / sec) : 0;
        m.speechRms = sec > 0 ? sqrt(ssq / sec) : 0;
        m.bright = sec > 0 ? bsum / sec : 0;
        m.env = env;
        for (CRXSRaw *r in segs) r.level = m.speechRms > 0 ? m.speechRms : m.rms;
        m.level90 = CRXSLevel90(env.bytes, (long)(env.length / sizeof(float)));
        for (CRXSRaw *r in segs) r.level90 = m.level90;
        if (segs.count > 1) CRXSLog(@"  gộp %lu đoạn k%d -> %.1fs", (unsigned long)segs.count, m.kind, sec);
        [out addObject:m];
    }
    return out;
}

static NSArray<CRXSRaw *> *CRXSExpand(NSArray<CRXSRaw *> *groups) {
    NSMutableArray *out = [NSMutableArray array];
    for (CRXSRaw *g in groups) {
        for (CRXSRaw *r in g.segments ?: @[g]) {
            r.voice = g.voice;
            r.voiceLevel = g.voiceLevel;
            if (r != g && !r.voiceLevel) r.level90 = g.level90;
            [out addObject:r];
        }
    }
    return out;
}

// Độ trong theo hình chuông quanh giọng tự nhiên (độ sáng ~0.35 ở 8kHz):
// phạt cả luồng chỉ có dải trầm (~0.02) lẫn luồng chỉ có dải cao (~2.0) — đều là dải con của bộ xử lý thoại iOS
static double CRXSClarity(CRXSRaw *r) {
    double b = fmax(r.bright, 1e-4), l = log(b / 0.35);
    return fmax(0.01, exp(-(l * l) / (2 * 0.8 * 0.8)));
}

static BOOL CRXSNatural(CRXSRaw *r) { return r.bright >= 0.08 && r.bright <= 1.0; }

// Từ một nhóm luồng CÙNG MỘT GIỌNG: lấy luồng tự nhiên; nếu chỉ có các dải tách rời thì cộng
// dải tối + dải sáng để dựng lại giọng đủ dải (chung một hệ số)
static NSArray<CRXSRaw *> *CRXSPickVoice(NSArray<CRXSRaw *> *members, int voice) {
    CRXSRaw *nat = nil, *dark = nil, *lite = nil;
    for (CRXSRaw *r in members) {   // members đã xếp theo trọng số giảm dần
        if (CRXSNatural(r)) { if (!nat) nat = r; }
        else if (r.bright < 0.08) { if (!dark) dark = r; }
        else if (!lite) lite = r;
    }
    NSArray *pick;
    if (nat) {
        pick = @[nat];
        nat.voiceLevel = 0;
        CRXSLog(@"  giọng %d: luồng tự nhiên sáng=%.3f", voice, nat.bright);
    } else if (dark && lite) {
        double lv = 10 * log10(pow(10, dark.level90 / 10) + pow(10, lite.level90 / 10));
        dark.voiceLevel = lv; lite.voiceLevel = lv;
        pick = @[dark, lite];
        CRXSLog(@"  giọng %d: ghép dải trầm (sáng=%.3f) + dải cao (sáng=%.3f) -> đủ dải", voice, dark.bright, lite.bright);
    } else {
        CRXSRaw *b = members.firstObject;
        b.voiceLevel = 0;
        pick = @[b];
        CRXSLog(@"  giọng %d: chỉ có 1 dải (sáng=%.3f)", voice, b.bright);
    }
    for (CRXSRaw *r in pick) r.voice = voice;
    return pick;
}

- (NSArray<CRXSRaw *> *)selectStreams:(NSArray<CRXSRaw *> *)raw callSeconds:(double)callSec {
    const double kSilence = 0.0018; // ≈ -55 dBFS
    NSArray<CRXSRaw *> *all = [self mergeGroups:raw];
    NSMutableArray *audible = [NSMutableArray array];
    for (CRXSRaw *r in all) if (r.seconds >= 1.0 && r.rms > kSilence) [audible addObject:r];

    if (!CRXSPrefBool(CRXSPrefs(), kSmartFilter, YES)) return CRXSExpand(audible);

    // Luồng cuộc gọi kéo dài gần suốt cuộc gọi; âm báo, nhạc chuông thì ngắn
    double minLen = callSec >= 6 ? callSec * 0.3 : 0;   // luồng có thể được tạo lại giữa cuộc gọi (đổi loa/tai nghe)
    NSMutableArray *longEnough = [NSMutableArray array];
    for (CRXSRaw *r in audible) if (r.seconds >= minLen) [longEnough addObject:r];
    if (!longEnough.count) {
        // không luồng nào đủ dài: lấy các luồng dài nhất (sai số 30%)
        double maxSec = 0;
        for (CRXSRaw *r in audible) maxSec = MAX(maxSec, r.seconds);
        for (CRXSRaw *r in audible) if (r.seconds >= maxSec * 0.7) [longEnough addObject:r];
        CRXSLog(@"cảnh báo: không có luồng dài >= %.0fs (dài nhất %.1fs)", minLen, maxSec);
    }

    NSComparator byWeight = ^NSComparisonResult(CRXSRaw *x, CRXSRaw *y) {
        double wx = x.seconds * sqrt(x.rms) * CRXSClarity(x) * (x.kind <= 1 ? 1.3 : 1.0);
        double wy = y.seconds * sqrt(y.rms) * CRXSClarity(y) * (y.kind <= 1 ? 1.3 : 1.0);
        return wx > wy ? NSOrderedAscending : (wx < wy ? NSOrderedDescending : NSOrderedSame);
    };
    // Gom luồng thành từng GIỌNG: luồng trùng đường độ to (r > 0.4) với đại diện nhóm = cùng giọng
    NSArray *(^clusters)(NSArray *) = ^NSArray *(NSArray *pool) {
        NSArray *rk = [pool sortedArrayUsingComparator:byWeight];
        if (rk.count > 16) rk = [rk subarrayWithRange:NSMakeRange(0, 16)];
        NSMutableArray<NSMutableArray *> *cl = [NSMutableArray array];
        for (CRXSRaw *r in rk) {
            NSMutableArray *home = nil;
            for (NSMutableArray *c in cl) if (CRXSEnvCorr(c.firstObject, r) > 0.4) { home = c; break; }
            if (home) [home addObject:r]; else [cl addObject:[NSMutableArray arrayWithObject:r]];
        }
        return cl;
    };

    // 0) Tầng phần cứng (k4 = micro thật, k5 = loa thật) — tiếng đủ dải, trong nhất (cách của AudioRecorder)
    {
        CRXSRaw *dIn = nil, *dOut = nil;
        double wIn = 0, wOut = 0;
        for (CRXSRaw *r in audible) {
            if (r.seconds < MAX(1.0, callSec * 0.3)) continue;
            double w = r.seconds * sqrt(r.rms) * (CRXSNatural(r) ? 1.0 : 0.2);
            if (r.kind == 4 && w > wIn) { wIn = w; dIn = r; }
            if (r.kind == 5 && w > wOut) { wOut = w; dOut = r; }
        }
        if (dIn && dOut) {
            CRXSLog(@"  dùng tầng phần cứng: mic sáng=%.3f, loa sáng=%.3f", dIn.bright, dOut.bright);
            dIn.voice = 0; dIn.voiceLevel = 0;
            dOut.voice = 1; dOut.voiceLevel = 0;
            return CRXSExpand(@[dIn, dOut]);
        }
        if (dIn || dOut) CRXSLog(@"  tầng phần cứng chỉ có %@, bỏ qua", dIn ? @"mic" : @"loa");
        NSPredicate *notDev = [NSPredicate predicateWithBlock:^BOOL(CRXSRaw *r, id b) { return r.kind != 4 && r.kind != 5; }];
        [audible filterUsingPredicate:notDev];
        [longEnough filterUsingPredicate:notDev];
    }

    // 1) Có luồng mic (k0, app VoIP): giọng mình = mic; giọng bên kia = nhóm tốt nhất trong các luồng còn lại
    CRXSRaw *mic = nil;
    for (CRXSRaw *r in [audible sortedArrayUsingComparator:byWeight]) {
        if (r.kind == CRXSKindMicValue && r.seconds >= MAX(1.0, callSec * 0.2)) { mic = r; break; }
    }
    if (mic) {
        mic.voice = 0; mic.voiceLevel = 0;
        NSMutableArray *keep = [NSMutableArray arrayWithObject:mic];
        NSMutableArray *others = [NSMutableArray array];
        for (CRXSRaw *r in longEnough) if (r.kind != CRXSKindMicValue) [others addObject:r];
        NSArray *cl = clusters(others);
        if (cl.count) [keep addObjectsFromArray:CRXSPickVoice(cl.firstObject, 1)];
        return CRXSExpand(keep);
    }

    // 2) Cuộc gọi SIM (chỉ có luồng k3): 2 nhóm giọng mạnh nhất, mỗi giọng một kênh
    CRXSLog(@"  không có luồng mic k0 dùng được, gom theo giọng");
    NSArray *cl = clusters(longEnough);
    for (NSUInteger i = 0; i < cl.count; i++) {
        NSArray *c = cl[i];
        CRXSLog(@"  nhóm %lu: %lu luồng, đại diện sáng=%.3f rms=%.4f", (unsigned long)i, (unsigned long)c.count,
                ((CRXSRaw *)c.firstObject).bright, ((CRXSRaw *)c.firstObject).rms);
    }
    NSMutableArray *keep = [NSMutableArray array];
    for (NSUInteger i = 0; i < MIN((NSUInteger)2, cl.count); i++) [keep addObjectsFromArray:CRXSPickVoice(cl[i], (int)i)];
    // Nhóm thứ 3 (ví dụ giọng mình ở luồng được tạo lại giữa cuộc gọi): giữ nếu có tiếng nói thật và đủ dài
    if (cl.count > 2) {
        CRXSRaw *c = ((NSArray *)cl[2]).firstObject;
        if (CRXSNatural(c) && c.seconds >= callSec * 0.3 && c.rms > 0.01) {
            CRXSLog(@"  giữ thêm nhóm 2 (%.1fs, sáng=%.3f)", c.seconds, c.bright);
            [keep addObjectsFromArray:CRXSPickVoice(cl[2], 2)];
        }
    }
    return CRXSExpand(keep.count ? keep : longEnough);
}

#pragma mark - Trộn & mã hoá AAC

// ---- Bộ lọc thông cao (bỏ tiếng ù < ~90Hz), biquad RBJ ----
typedef struct { double b0, b1, b2, a1, a2, x1, x2, y1, y2; } CRXSBiquad;

static CRXSBiquad CRXSHighPass(double fc, double fs) {
    double w0 = 2 * M_PI * fc / fs, cw = cos(w0), al = sin(w0) / (2 * 0.7071);
    double a0 = 1 + al;
    CRXSBiquad q = {0};
    q.b0 = (1 + cw) / 2 / a0; q.b1 = -(1 + cw) / a0; q.b2 = (1 + cw) / 2 / a0;
    q.a1 = -2 * cw / a0;      q.a2 = (1 - al) / a0;
    return q;
}

static CRXSBiquad CRXSLowPass(double fc, double fs) {
    double w0 = 2 * M_PI * fc / fs, cw = cos(w0), al = sin(w0) / (2 * 0.7071);
    double a0 = 1 + al;
    CRXSBiquad q = {0};
    q.b0 = (1 - cw) / 2 / a0; q.b1 = (1 - cw) / a0; q.b2 = (1 - cw) / 2 / a0;
    q.a1 = -2 * cw / a0;      q.a2 = (1 - al) / a0;
    return q;
}

static inline float CRXSBiquadRun(CRXSBiquad *q, float x) {
    double y = q->b0 * x + q->b1 * q->x1 + q->b2 * q->x2 - q->a1 * q->y1 - q->a2 * q->y2;
    q->x2 = q->x1; q->x1 = x; q->y2 = q->y1; q->y1 = y;
    return (float)y;
}

// ---- Lọc ồn theo dải tần: học phổ ồn nền (bám cực tiểu), trừ đi liên tục kể cả khi đang nói ----
#define NR_N 512
#define NR_H 256
typedef struct {
    FFTSetup setup;
    float win[NR_N], inbuf[NR_N], acc[NR_N], frame[NR_N], re[NR_N / 2], im[NR_N / 2];
    float psd[NR_N / 2 + 1], noise[NR_N / 2 + 1], gprev[NR_N / 2 + 1];
    int pos, frames;
    float *fifo; int fifoN, fifoCap;
} CRXSNR;

static CRXSNR *CRXSNRCreate(void) {
    CRXSNR *n = calloc(1, sizeof(CRXSNR));
    n->setup = vDSP_create_fftsetup(9, FFT_RADIX2);   // 2^9 = 512
    for (int i = 0; i < NR_N; i++) n->win[i] = sqrtf(0.5f * (1 - cosf(2 * (float)M_PI * i / NR_N)));
    n->pos = NR_N - NR_H;
    n->fifoCap = NR_H * 4 + kChunk * 2;
    n->fifo = calloc(n->fifoCap, sizeof(float));
    n->fifoN = NR_H;                                  // độ trễ cố định H mẫu (mọi luồng như nhau)
    for (int k = 0; k <= NR_N / 2; k++) n->gprev[k] = 1;
    return n;
}

static void CRXSNRFree(CRXSNR *n) {
    if (!n) return;
    vDSP_destroy_fftsetup(n->setup);
    free(n->fifo);
    free(n);
}

static void CRXSNRFrame(CRXSNR *n) {
    for (int i = 0; i < NR_N; i++) n->frame[i] = n->inbuf[i] * n->win[i];
    DSPSplitComplex sc = { n->re, n->im };
    vDSP_ctoz((DSPComplex *)n->frame, 2, &sc, 1, NR_N / 2);
    vDSP_fft_zrip(n->setup, &sc, 1, 9, FFT_FORWARD);
    float g[NR_N / 2 + 1];
    for (int k = 0; k <= NR_N / 2; k++) {
        float r = k == 0 ? n->re[0] : (k == NR_N / 2 ? n->im[0] : n->re[k]);
        float i = (k == 0 || k == NR_N / 2) ? 0 : n->im[k];
        float P = r * r + i * i + 1e-12f;
        n->psd[k] = n->frames ? 0.7f * n->psd[k] + 0.3f * P : P;
        if (n->frames < 8) n->noise[k] = n->frames ? fminf(n->noise[k], n->psd[k]) : n->psd[k];
        else if (n->psd[k] < n->noise[k]) n->noise[k] = n->psd[k];        // bám cực tiểu
        else n->noise[k] *= 1.003f;                                          // nhích lên chậm (~1.6dB/s)
        // bám cực tiểu đánh giá thấp ồn ~3 lần -> bù; trừ dư 1.5 lần (đã thử trên bản ghi thật)
        float gk = 1.0f - 1.5f * 3.0f * n->noise[k] / P;
        gk = fmaxf(gk, 0.10f);                                              // tối đa -20dB, tránh "nước chảy"
        gk = 0.55f * n->gprev[k] + 0.45f * gk;                              // làm mượt theo thời gian
        n->gprev[k] = gk;
        g[k] = gk;
    }
    // làm mượt theo tần số (3 điểm)
    float gs[NR_N / 2 + 1];
    for (int k = 0; k <= NR_N / 2; k++) {
        float a = g[k > 0 ? k - 1 : k], b = g[k], c = g[k < NR_N / 2 ? k + 1 : k];
        gs[k] = 0.25f * a + 0.5f * b + 0.25f * c;
    }
    n->re[0] *= gs[0];
    n->im[0] *= gs[NR_N / 2];
    for (int k = 1; k < NR_N / 2; k++) { n->re[k] *= gs[k]; n->im[k] *= gs[k]; }
    vDSP_fft_zrip(n->setup, &sc, 1, 9, FFT_INVERSE);
    vDSP_ztoc(&sc, 1, (DSPComplex *)n->frame, 2, NR_N / 2);
    const float scale = 1.0f / (2 * NR_N);
    for (int i = 0; i < NR_N; i++) n->acc[i] += n->frame[i] * scale * n->win[i];
    // xuất H mẫu đã hoàn chỉnh
    if (n->fifoN + NR_H <= n->fifoCap) {
        memcpy(n->fifo + n->fifoN, n->acc, NR_H * sizeof(float));
        n->fifoN += NR_H;
    }
    memmove(n->acc, n->acc + NR_H, (NR_N - NR_H) * sizeof(float));
    memset(n->acc + NR_N - NR_H, 0, NR_H * sizeof(float));
    memmove(n->inbuf, n->inbuf + NR_H, (NR_N - NR_H) * sizeof(float));
    n->pos = NR_N - NR_H;
    n->frames++;
}

// Xử lý tại chỗ cnt mẫu (đầu ra trễ NR_H mẫu so với đầu vào)
static void CRXSNRProcess(CRXSNR *n, float *x, UInt32 cnt) {
    for (UInt32 i = 0; i < cnt; i++) {
        n->inbuf[n->pos++] = x[i];
        if (n->pos == NR_N) CRXSNRFrame(n);
    }
    UInt32 take = (UInt32)MIN((int)cnt, n->fifoN);
    memcpy(x, n->fifo, take * sizeof(float));
    if (take < cnt) memset(x + take, 0, (cnt - take) * sizeof(float));
    memmove(n->fifo, n->fifo + take, (n->fifoN - take) * sizeof(float));
    n->fifoN -= take;
}

// Trạng thái xử lý cho từng luồng
typedef struct {
    ExtAudioFileRef f;
    UInt64 pad;          // khung im lặng chèn đầu để canh thời điểm
    BOOL alive;
    int ch;              // 0 trái, 1 phải (stereo)
    double gain;         // chuẩn hoá riêng từng giọng
    CRXSBiquad hp;
    CRXSBiquad lp1, lp2;  // low-pass bậc 4 cho giọng bên kia
    BOOL useLP;
    double env, gateGain; // (cũ) giảm ồn khi im lặng
    CRXSNR *nr;           // lọc ồn theo dải tần
} CRXSStream;

static void CRXSMaxQualitySRC(ExtAudioFileRef f) {
    AudioConverterRef conv = NULL; UInt32 sz = sizeof(conv);
    if (ExtAudioFileGetProperty(f, kExtAudioFileProperty_AudioConverter, &sz, &conv) != noErr || !conv) return;
    UInt32 q = kAudioConverterQuality_Max;
    AudioConverterSetProperty(conv, kAudioConverterSampleRateConverterQuality, sizeof(q), &q);
    UInt32 cx = kAudioConverterSampleRateConverterComplexity_Mastering;
    AudioConverterSetProperty(conv, kAudioConverterSampleRateConverterComplexity, sizeof(cx), &cx);
    CFArrayRef cfg = NULL;
    ExtAudioFileSetProperty(f, kExtAudioFileProperty_ConverterConfig, sizeof(cfg), &cfg);
}

- (BOOL)mix:(NSArray<CRXSRaw *> *)streams to:(NSString *)outPath {
    NSDictionary *p = CRXSPrefs();
    NSInteger quality = CRXSPrefInt(p, kQuality, 1);
    BOOL stereo = CRXSPrefBool(p, kStereoSplit, NO);
    NSInteger boost = p[kBoostLevel] ? CRXSPrefInt(p, kBoostLevel, 1) : (CRXSPrefBool(p, kVoiceBoost, YES) ? 1 : 0);
    BOOL denoise = CRXSPrefBool(p, kDenoise, YES);
    BOOL smooth = CRXSPrefBool(p, kSmoothRemote, YES);

    // Chuẩn 32kHz = đúng tần số gốc của VoLTE (không phải chuyển đổi); Cao/Gốc 48kHz
    const double rates[]   = { 16000, 32000, 48000, 48000 };
    const UInt32 bitrates[] = { 32000, 64000, 128000, 0 };
    quality = MAX(0, MIN(3, quality));
    double rate = rates[quality];
    UInt32 nCh = stereo ? 2 : 1;
    UInt32 bitrate = stereo && quality < 3 ? (UInt32[]){48000, 96000, 192000}[quality] : bitrates[quality];

    NSUInteger n = MIN(streams.count, (NSUInteger)32);   // mỗi luồng có thể gồm nhiều đoạn
    CRXSStream st[32];
    memset(st, 0, sizeof(st));
    double minTag = DBL_MAX;
    for (NSUInteger i = 0; i < n; i++) minTag = MIN(minTag, streams[i].tagMs);
    AudioStreamBasicDescription cf = [self floatMono:rate];

    const double kTargetDb = -16.0;   // phân vị 90 của giọng nói sau chuẩn hoá (≈ -20 dBFS trung bình)
    for (NSUInteger i = 0; i < n; i++) {
        CRXSRaw *r = streams[i];
        if (ExtAudioFileOpenURL((__bridge CFURLRef)[NSURL fileURLWithPath:r.path], &st[i].f) != noErr) { st[i].f = NULL; continue; }
        ExtAudioFileSetProperty(st[i].f, kExtAudioFileProperty_ClientDataFormat, sizeof(cf), &cf);
        CRXSMaxQualitySRC(st[i].f);
        st[i].alive = YES;
        st[i].pad = (UInt64)((r.tagMs - minTag) / 1000.0 * rate);
        st[i].ch = r.voice >= 0 ? (r.voice % 2) : (r.kind == 1 ? 1 : 0);   // giọng 0 = trái, giọng 1 = phải   // các đoạn cùng luồng chung 1 kênh   // mic = mình (trái), loa = người kia (phải)
        // Cân 2 giọng ngang nhau (tương đối, ±12dB); mức tổng chỉnh ở lượt 2
        double lv = r.voiceLevel != 0 ? r.voiceLevel : r.level90;   // các dải của cùng giọng dùng chung hệ số
        st[i].gain = fmin(4.0, fmax(1e-3, pow(10, (kTargetDb - lv) / 20)));   // có luồng nội bộ biên độ >1 (rms 5–11): phải hạ sâu, nếu không giọng kia bị ép nhỏ
        if (denoise) st[i].nr = CRXSNRCreate();
        st[i].hp = CRXSHighPass(90, rate);
        if (smooth && r.kind != 0 && r.kind != 4) {
            AudioStreamBasicDescription src = {0}; UInt32 sz = sizeof(src);
            ExtAudioFileGetProperty(st[i].f, kExtAudioFileProperty_FileDataFormat, &sz, &src);
            double srcRate = src.mSampleRate > 0 ? src.mSampleRate : rate;
            double fc = fmin(fmin(0.45 * srcRate, 12000.0), 0.45 * rate);
            if (fc > 1000) { st[i].lp1 = CRXSLowPass(fc, rate); st[i].lp2 = CRXSLowPass(fc, rate); st[i].useLP = YES; }
        }
        CRXSLog(@"  luồng k%d: mức %.1f dB -> hệ số %.2f", r.kind, r.level90, st[i].gain);
    }

    // ---------- Lượt 1: trộn ra file tạm float (không ép âm lượng) ----------
    NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"crxs_mix.caf"];
    [NSFileManager.defaultManager removeItemAtPath:tmpPath error:nil];
    AudioStreamBasicDescription ocf = cf;
    ocf.mChannelsPerFrame = nCh;
    ocf.mBytesPerFrame = ocf.mBytesPerPacket = 4 * nCh;   // float xen kẽ
    ExtAudioFileRef tmpF = NULL;
    if (ExtAudioFileCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:tmpPath], kAudioFileCAFType, &ocf, NULL,
                                  kAudioFileFlags_EraseFile, &tmpF) != noErr) {
        CRXSLog(@"tạo file tạm lỗi");
        for (NSUInteger i = 0; i < n; i++) { if (st[i].f) ExtAudioFileDispose(st[i].f); CRXSNRFree(st[i].nr); }
        return NO;
    }
    float tmp[kChunk], mix[kChunk * 2];
    while (1) {
        memset(mix, 0, sizeof(mix));
        UInt32 produced = 0;
        BOOL any = NO;
        for (NSUInteger i = 0; i < n; i++) {
            if (!st[i].alive) continue;
            any = YES;
            UInt32 off = 0;
            if (st[i].pad) { off = (UInt32)MIN((UInt64)kChunk, st[i].pad); st[i].pad -= off; }
            UInt32 want = kChunk - off, got = want;
            if (want) {
                AudioBufferList abl = { 1, { { 1, (UInt32)(want * sizeof(float)), tmp } } };
                if (ExtAudioFileRead(st[i].f, &got, &abl) != noErr || got == 0) { st[i].alive = NO; got = 0; }
                for (UInt32 k = 0; k < got; k++) {
                    float x = tmp[k] * (float)st[i].gain;
                    if (st[i].useLP) x = CRXSBiquadRun(&st[i].lp2, CRXSBiquadRun(&st[i].lp1, x));
                    if (denoise) x = CRXSBiquadRun(&st[i].hp, x);
                    tmp[k] = x;
                }
                if (st[i].nr && got) CRXSNRProcess(st[i].nr, tmp, got);
                for (UInt32 k = 0; k < got; k++) {
                    UInt32 idx = off + k;
                    if (nCh == 2) mix[idx * 2 + st[i].ch] += tmp[k];
                    else mix[idx] += tmp[k];
                }
            }
            produced = MAX(produced, off + got);
        }
        if (!any || produced == 0) break;
        AudioBufferList ob = { 1, { { nCh, (UInt32)(produced * nCh * sizeof(float)), mix } } };
        if (ExtAudioFileWrite(tmpF, produced, &ob) != noErr) break;
    }
    ExtAudioFileDispose(tmpF);
    for (NSUInteger i = 0; i < n; i++) { if (st[i].f) ExtAudioFileDispose(st[i].f); CRXSNRFree(st[i].nr); }

    // ---------- Lượt 2a: đo độ to thật của bản trộn ----------
    ExtAudioFileRef in = NULL;
    if (ExtAudioFileOpenURL((__bridge CFURLRef)[NSURL fileURLWithPath:tmpPath], &in) != noErr) return NO;
    ExtAudioFileSetProperty(in, kExtAudioFileProperty_ClientDataFormat, sizeof(ocf), &ocf);
    UInt32 fw = (UInt32)(0.05 * rate);           // khung 50ms
    NSMutableData *frames = [NSMutableData data];
    double fsum = 0; UInt32 fcnt = 0; float peak = 0;
    while (1) {
        UInt32 got = kChunk;
        AudioBufferList ab = { 1, { { nCh, (UInt32)(kChunk * nCh * sizeof(float)), mix } } };
        if (ExtAudioFileRead(in, &got, &ab) != noErr || got == 0) break;
        for (UInt32 k = 0; k < got; k++) {
            double e = 0;
            for (UInt32 c = 0; c < nCh; c++) { float v = mix[k * nCh + c]; e += v * v; peak = fmaxf(peak, fabsf(v)); }
            fsum += e / nCh;
            if (++fcnt == fw) {
                float db = (float)(10 * log10(fsum / fw + 1e-12));
                [frames appendBytes:&db length:sizeof(db)];
                fsum = 0; fcnt = 0;
            }
        }
    }
    double L = CRXSLevel90(frames.bytes, (long)(frames.length / sizeof(float)));
    double maxUp = boost == 2 ? 8.0 : (boost == 1 ? 4.0 : 1.0);   // Tăng âm chỉ giới hạn mức TĂNG; luôn được phép GIẢM
    double g = fmin(maxUp, pow(10, (kTargetDb - L) / 20));
    CRXSLog(@"  bản trộn: mức %.1f dB, đỉnh %.2f -> hệ số chung %.2f", L, peak, g);

    // ---------- Lượt 2b: hệ số chung + nén nhẹ + limiter nhìn trước -> file nén ----------
    AudioStreamBasicDescription ofmt = {0};
    ofmt.mSampleRate = rate;
    ofmt.mChannelsPerFrame = nCh;
    if (quality == 3) {
        ofmt.mFormatID = kAudioFormatAppleLossless;
        ofmt.mFormatFlags = kAppleLosslessFormatFlag_16BitSourceData;
        ofmt.mFramesPerPacket = 4096;
    } else {
        ofmt.mFormatID = kAudioFormatMPEG4AAC;
    }
    ExtAudioFileRef out = NULL;
    [NSFileManager.defaultManager removeItemAtPath:outPath error:nil];
    if (ExtAudioFileCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:outPath], kAudioFileM4AType, &ofmt, NULL,
                                  kAudioFileFlags_EraseFile, &out) != noErr) {
        ExtAudioFileDispose(in);
        CRXSLog(@"tạo file ra lỗi");
        return NO;
    }
    ExtAudioFileSetProperty(out, kExtAudioFileProperty_ClientDataFormat, sizeof(ocf), &ocf);
    if (bitrate) {
        AudioConverterRef conv = NULL; UInt32 sz = sizeof(conv);
        if (ExtAudioFileGetProperty(out, kExtAudioFileProperty_AudioConverter, &sz, &conv) == noErr && conv) {
            AudioConverterSetProperty(conv, kAudioConverterEncodeBitRate, sizeof(bitrate), &bitrate);
            UInt32 q = kAudioConverterQuality_Max;
            AudioConverterSetProperty(conv, kAudioConverterCodecQuality, sizeof(q), &q);
            UInt32 mode = kAudioCodecBitRateControlMode_VariableConstrained;
            AudioConverterSetProperty(conv, kAudioCodecPropertyBitRateControlMode, sizeof(mode), &mode);
            CFArrayRef cfg = NULL;
            ExtAudioFileSetProperty(out, kExtAudioFileProperty_ConverterConfig, sizeof(cfg), &cfg);
        }
    }
    SInt64 zero = 0;
    ExtAudioFileSeek(in, zero);

    // Limiter nhìn trước 3ms: hạ âm lượng TRƯỚC khi gặp đỉnh, êm, không cắt dạng sóng
    const float ceiling = 0.84f;                 // -1.5 dBFS: chừa chỗ cho AAC (tránh vượt trần khi giải mã)
    const int D = MAX(8, (int)(0.003 * rate));
    float *dline = calloc((size_t)D * nCh, sizeof(float));
    long sampleIdx = 0; int dpos = 0;
    double limG = 1.0, hold = 1.0; int holdLeft = 0;
    const double limAtt = 1 - exp(-1.0 / (D / 4.0)), limRel = 1 - exp(-1.0 / (0.120 * rate));
    double compEnv = 0;
    const double compA = 1 - exp(-1.0 / (0.010 * rate)), compR = 1 - exp(-1.0 / (0.200 * rate));
    const double compThr = 0.25;                 // -12 dBFS, tỉ lệ 2:1 — chỉ chạm vào đoạn to
    float outBuf[kChunk * 2];
    long totalIn = 0;
    BOOL eof = NO;
    while (1) {
        UInt32 cnt = 0;
        if (!eof) {
            UInt32 got = kChunk;
            AudioBufferList ab = { 1, { { nCh, (UInt32)(kChunk * nCh * sizeof(float)), mix } } };
            if (ExtAudioFileRead(in, &got, &ab) != noErr || got == 0) { eof = YES; got = 0; }
            totalIn += got;
            cnt = got;
        }
        if (eof && cnt == 0) {                    // xả đường trễ bằng D mẫu im lặng
            long left = totalIn + D - sampleIdx;
            if (left <= 0) break;
            cnt = (UInt32)MIN((long)kChunk, left);
            memset(mix, 0, cnt * nCh * sizeof(float));
        }
        UInt32 o = 0;
        for (UInt32 k = 0; k < cnt; k++) {
            float pk = 0;
            for (UInt32 c = 0; c < nCh; c++) {
                float v = mix[k * nCh + c] * (float)g;
                mix[k * nCh + c] = v;
                pk = fmaxf(pk, fabsf(v));
            }
            if (boost) {   // nén 2:1 trên ngưỡng
                compEnv += (pk - compEnv) * (pk > compEnv ? compA : compR);
                float cg = compEnv > compThr ? (float)sqrt(compThr / compEnv) : 1.0f;
                for (UInt32 c = 0; c < nCh; c++) mix[k * nCh + c] *= cg;
                pk *= cg;
            }
            // Giữ mức hạ thấp nhất trong D mẫu: đỉnh vừa vào sẽ ra khỏi đường trễ sau đúng D mẫu
            double nd = pk > ceiling ? ceiling / pk : 1.0;
            if (nd <= hold) { hold = nd; holdLeft = D; }
            else if (--holdLeft <= 0) { hold = nd; holdLeft = 0; }
            limG += (hold - limG) * (hold < limG ? limAtt : limRel);
            BOOL emit = sampleIdx >= D;           // mẫu trong đường trễ đã hợp lệ
            for (UInt32 c = 0; c < nCh; c++) {
                float delayed = dline[dpos * nCh + c];
                dline[dpos * nCh + c] = mix[k * nCh + c];
                if (emit) {
                    float y = delayed * (float)limG;
                    outBuf[o * nCh + c] = fmaxf(-ceiling, fminf(ceiling, y));   // chốt an toàn
                }
            }
            if (emit) o++;
            dpos = (dpos + 1) % D;
            sampleIdx++;
        }
        if (o) {
            AudioBufferList ob = { 1, { { nCh, (UInt32)(o * nCh * sizeof(float)), outBuf } } };
            if (ExtAudioFileWrite(out, o, &ob) != noErr) break;
        }
    }
    free(dline);
    ExtAudioFileDispose(in);
    ExtAudioFileDispose(out);
    [NSFileManager.defaultManager removeItemAtPath:tmpPath error:nil];
    CRXSLog(@"trộn: %.0f Hz, %u kênh, %u bps%@, tăng âm %ld, lọc ồn %d", rate, (unsigned)nCh, (unsigned)bitrate,
            quality == 3 ? @" (ALAC)" : @"", (long)boost, denoise);
    return YES;
}

#pragma mark - Hoàn tất một cuộc gọi

- (void)assemble:(CRXSCall *)c endMs:(double)endMs {
    if ([c.bundleID isEqualToString:@"telephony"]) {
        for (int i = 0; i < 5 && !CRXSDigits(c.number).length; i++) {
            [self fillFromHistory:c];
            if (!CRXSDigits(c.number).length) [NSThread sleepForTimeInterval:1.0];
        }
        [self fillFromContacts:c];
    }
    [self resolveVoipNumber:c];
    if (!c.name.length) c.name = c.number ?: @"";
    NSDictionary *p = CRXSPrefs();
    NSFileManager *fm = NSFileManager.defaultManager;
    double callSec = (endMs - c.startMs) / 1000.0;
    NSArray<CRXSRaw *> *raw = [self collectRaw:c endMs:endMs];
    BOOL keepRaw = CRXSPrefBool(p, kDebugKeepRaw, NO);
    NSString *recID = [NSUUID UUID].UUIDString;

    void (^disposeRaw)(void) = ^{
        NSString *dst = [CRXS_RAW_DIR stringByAppendingPathComponent:recID];
        if (keepRaw) [fm createDirectoryAtPath:dst withIntermediateDirectories:YES attributes:nil error:nil];
        for (CRXSRaw *r in raw) {
            if (keepRaw) [fm moveItemAtPath:r.path toPath:[dst stringByAppendingPathComponent:r.path.lastPathComponent] error:nil];
            else [fm removeItemAtPath:r.path error:nil];
        }
    };

    for (CRXSRaw *r in raw)
        CRXSLog(@"  luồng k%d %.1fs rms=%.4f sáng=%.3f %@", r.kind, r.seconds, r.rms, r.bright, r.path.lastPathComponent);

    if (callSec < CRXSPrefInt(p, kMinDuration, 3)) {
        CRXSLog(@"cuộc gọi %.1fs ngắn hơn ngưỡng, bỏ", callSec);
        disposeRaw(); return;
    }
    NSArray *sel = [self selectStreams:raw callSeconds:callSec];
    for (CRXSRaw *r in sel) CRXSLog(@"  -> chọn k%d %.1fs rms=%.4f sáng=%.3f", r.kind, r.seconds, r.rms, r.bright);
    if (!sel.count) {
        CRXSLog(@"không tìm thấy luồng âm thanh hợp lệ (%lu file thô)", (unsigned long)raw.count);
        disposeRaw(); return;
    }

    NSDate *date = [NSDate dateWithTimeIntervalSince1970:c.startMs / 1000.0];
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"yyyyMMdd_HHmmss";
    NSString *who = CRXSDigits(c.number).length ? CRXSDigits(c.number) : @"voip";
    NSString *file = [NSString stringWithFormat:@"%@_%@.m4a", [df stringFromDate:date], who];
    NSString *outPath = [CRXS_REC_DIR stringByAppendingPathComponent:file];

    if (![self mix:sel to:outPath]) { disposeRaw(); return; }
    disposeRaw();

    unsigned long long size = [fm attributesOfItemAtPath:outPath error:nil].fileSize;
    NSMutableArray *idx = CRXSLoadIndex(); // luôn đọc lại: app có thể vừa sửa
    [idx insertObject:[@{ rID: recID, rFile: file, rName: c.name ?: @"",
                          rNumber: c.number ?: @"", rSource: c.bundleID ?: @"telephony",
                          rOutgoing: @(c.outgoing), rDate: date, rDuration: @(round(callSec)),
                          rSize: @(size), rStarred: @NO, rNote: @"", rVoipID: c.voipID ?: @"" } mutableCopy] atIndex:0];
    CRXSSaveIndex(idx);
    CRXSLog(@"đã lưu %@ (%.0fs, %llu bytes, %lu luồng)", file, callSec, size, (unsigned long)sel.count);
    [self applyRetention];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR(CRXS_N_UPDATED), NULL, NULL, YES);
    CRXSBackupPending(NO, nil);   // tự sao lưu (Telegram / iCloud Drive) nếu đã bật
}

#pragma mark - Tự dọn dẹp

- (void)applyRetention { CRXSApplyRetention(); }

@end
