#import "CRXSListViewController.h"
#import "CRXSPlayerViewController.h"
#import "CRXSSettingsViewController.h"
#import "CRXSShared.h"
#import <AVFoundation/AVFoundation.h>
#import <Contacts/Contacts.h>
#import <objc/message.h>
#include <sqlite3.h>
#import <LinkPresentation/LinkPresentation.h>
#import "CRXSAppPickerViewController.h"
#import "CRXSCalendarViewController.h"
#import "CRXSBackup.h"

NSString *CRXSFormatDuration(double sec) {
    int s = (int)llround(sec);
    if (s >= 3600) return [NSString stringWithFormat:@"%d:%02d:%02d", s / 3600, (s / 60) % 60, s % 60];
    return [NSString stringWithFormat:@"%02d:%02d", s / 60, s % 60];
}

NSString *CRXSFormatSize(unsigned long long b) {
    double mb = b / 1048576.0;
    if (mb >= 1024) return [NSString stringWithFormat:@"%.1f GB", mb / 1024];
    if (mb >= 1) return [NSString stringWithFormat:@"%.0f MB", mb];
    return [NSString stringWithFormat:@"%.2f MB", mb];
}

#pragma mark - Cell
// Bố cục kiểu AudioRecorder:
//  [avatar▶]  Tên / số                         00:42 - 0.3 MB
//             [icon app] →0865128887         ★ 07/12 21:13

@interface CRXSRecordCell : UITableViewCell
@property (nonatomic, strong) UIView *avatar;
@property (nonatomic, strong) UIImageView *avatarIcon, *playBadge, *srcIcon, *star;
@property (nonatomic, strong) UILabel *avatarLetter, *nameL, *subL, *metaL, *timeL;
@property (nonatomic, strong) UIButton *playB;   // phủ lên avatar: chạm để nghe nhanh
@property (nonatomic, strong) UIProgressView *prog;
@property (nonatomic, copy) NSString *metaNormal;
- (void)configure:(NSDictionary *)r sources:(NSArray *)sources;
- (void)setPlaying:(BOOL)playing;
- (void)setActive:(BOOL)active current:(double)cur total:(double)total;
@end

// Màu hướng cuộc gọi (dùng chung cho ô, bộ lọc)
static UIColor *CRXSDirColor(BOOL outgoing) { return outgoing ? UIColor.systemGreenColor : UIColor.systemBlueColor; }

@implementation CRXSRecordCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if ((self = [super initWithStyle:style reuseIdentifier:rid])) {
        const CGFloat fs = CRXSFontScale();
        const CGFloat A = round(28 * fs);       // cỡ icon cuộc gọi (2/3 bản cũ)
        const CGFloat B = round(17 * fs);       // cỡ nút ▶
        const CGFloat I = round(17 * fs);       // cỡ icon app
        _avatar = [UIView new];
        _avatar.backgroundColor = UIColor.systemGray2Color;
        _avatar.layer.cornerRadius = round(A * 0.22);   // vuông bo góc
        _avatar.layer.cornerCurve = kCACornerCurveContinuous;
        _avatarIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"person"
            withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:18 * fs weight:UIImageSymbolWeightRegular]]];
        _avatarIcon.tintColor = UIColor.whiteColor;
        _avatarLetter = [UILabel new];
        _avatarLetter.font = [UIFont systemFontOfSize:17 * fs weight:UIFontWeightMedium];
        _avatarLetter.textColor = UIColor.whiteColor;
        _avatarLetter.textAlignment = NSTextAlignmentCenter;
        _playBadge = [UIImageView new];
        _playBadge.backgroundColor = UIColor.systemBackgroundColor;
        _playBadge.layer.cornerRadius = B / 2;
        _playBadge.clipsToBounds = YES;
        _playBadge.layer.borderWidth = 2;
        _playBadge.layer.borderColor = UIColor.systemBackgroundColor.CGColor;
        _prog = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
        _prog.progressTintColor = UIColor.systemOrangeColor;
        _prog.trackTintColor = [UIColor.systemGrayColor colorWithAlphaComponent:0.3];
        _prog.hidden = YES;
        _playB = [UIButton buttonWithType:UIButtonTypeCustom];

        _nameL = [UILabel new];
        _nameL.font = [UIFont systemFontOfSize:16 * fs weight:UIFontWeightMedium];
        _subL = [UILabel new];
        _subL.font = [UIFont monospacedDigitSystemFontOfSize:14 * fs weight:UIFontWeightRegular];
        _subL.textColor = UIColor.secondaryLabelColor;
        _metaL = [UILabel new];
        _metaL.font = [UIFont monospacedDigitSystemFontOfSize:12.5 * fs weight:UIFontWeightRegular];
        _metaL.textColor = UIColor.tertiaryLabelColor;
        _metaL.textAlignment = NSTextAlignmentRight;
        _timeL = [UILabel new];
        _timeL.font = [UIFont monospacedDigitSystemFontOfSize:14.5 * fs weight:UIFontWeightRegular];
        _timeL.textColor = UIColor.systemBlueColor;
        _timeL.textAlignment = NSTextAlignmentRight;
        for (UILabel *l in @[_nameL, _subL]) l.lineBreakMode = NSLineBreakByTruncatingTail;

        _srcIcon = [UIImageView new];
        _srcIcon.contentMode = UIViewContentModeScaleAspectFill;
        _srcIcon.layer.cornerRadius = round(I * 0.23); _srcIcon.clipsToBounds = YES;
        _star = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"star"]];
        _star.tintColor = UIColor.systemYellowColor;
        _star.contentMode = UIViewContentModeScaleAspectFit;

        for (UIView *v in @[_avatarIcon, _avatarLetter]) { v.translatesAutoresizingMaskIntoConstraints = NO; [_avatar addSubview:v]; }
        for (UIView *v in @[_avatar, _playBadge, _playB, _nameL, _subL, _metaL, _timeL, _srcIcon, _star, _prog]) {
            v.translatesAutoresizingMaskIntoConstraints = NO;
            [self.contentView addSubview:v];
        }
        [_nameL setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        [_subL setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        [_metaL setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_timeL setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UILayoutGuide *g = self.contentView.layoutMarginsGuide;
        UIView *cv = self.contentView;
        [NSLayoutConstraint activateConstraints:@[
            [_avatar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
            [_avatar.centerYAnchor constraintEqualToAnchor:cv.centerYAnchor],
            [_avatar.widthAnchor constraintEqualToConstant:A], [_avatar.heightAnchor constraintEqualToConstant:A],
            [_avatarIcon.centerXAnchor constraintEqualToAnchor:_avatar.centerXAnchor],
            [_avatarIcon.centerYAnchor constraintEqualToAnchor:_avatar.centerYAnchor],
            [_avatarLetter.centerXAnchor constraintEqualToAnchor:_avatar.centerXAnchor],
            [_avatarLetter.centerYAnchor constraintEqualToAnchor:_avatar.centerYAnchor],
            [_playBadge.trailingAnchor constraintEqualToAnchor:_avatar.trailingAnchor constant:5],
            [_playBadge.bottomAnchor constraintEqualToAnchor:_avatar.bottomAnchor constant:5],
            [_prog.leadingAnchor constraintEqualToAnchor:_nameL.leadingAnchor],
            [_prog.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
            [_prog.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-2],
            [_prog.heightAnchor constraintEqualToConstant:3],
            [_playBadge.widthAnchor constraintEqualToConstant:B], [_playBadge.heightAnchor constraintEqualToConstant:B],
            [_playB.leadingAnchor constraintEqualToAnchor:_avatar.leadingAnchor constant:-6],
            [_playB.trailingAnchor constraintEqualToAnchor:_avatar.trailingAnchor constant:6],
            [_playB.topAnchor constraintEqualToAnchor:_avatar.topAnchor constant:-6],
            [_playB.bottomAnchor constraintEqualToAnchor:_avatar.bottomAnchor constant:6],

            [_nameL.leadingAnchor constraintEqualToAnchor:_avatar.trailingAnchor constant:13],
            [_nameL.topAnchor constraintEqualToAnchor:cv.topAnchor constant:7],
            [_nameL.trailingAnchor constraintLessThanOrEqualToAnchor:_metaL.leadingAnchor constant:-8],
            [_metaL.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
            [_metaL.firstBaselineAnchor constraintEqualToAnchor:_nameL.firstBaselineAnchor],

            [_srcIcon.leadingAnchor constraintEqualToAnchor:_nameL.leadingAnchor],
            [_srcIcon.centerYAnchor constraintEqualToAnchor:_subL.centerYAnchor],
            [_srcIcon.widthAnchor constraintEqualToConstant:I], [_srcIcon.heightAnchor constraintEqualToConstant:I],
            [_subL.leadingAnchor constraintEqualToAnchor:_srcIcon.trailingAnchor constant:5],
            [_subL.topAnchor constraintEqualToAnchor:_nameL.bottomAnchor constant:3],
            [_subL.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-7],
            [_subL.trailingAnchor constraintLessThanOrEqualToAnchor:_star.leadingAnchor constant:-6],
            [_timeL.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
            [_timeL.firstBaselineAnchor constraintEqualToAnchor:_subL.firstBaselineAnchor],
            [_star.trailingAnchor constraintEqualToAnchor:_timeL.leadingAnchor constant:-6],
            [_star.centerYAnchor constraintEqualToAnchor:_timeL.centerYAnchor],
            [_star.widthAnchor constraintEqualToConstant:14], [_star.heightAnchor constraintEqualToConstant:14],
        ]];
        [self setPlaying:NO];
    }
    return self;
}

- (void)setActive:(BOOL)active current:(double)cur total:(double)total {
    self.prog.hidden = !active;
    if (!active) { self.metaL.text = self.metaNormal; self.metaL.textColor = UIColor.tertiaryLabelColor; return; }
    self.prog.progress = total > 0 ? (float)(cur / total) : 0;
    self.metaL.text = [NSString stringWithFormat:@"%@ / %@", CRXSFormatDuration(cur), CRXSFormatDuration(total)];
    self.metaL.textColor = UIColor.systemOrangeColor;
}

- (void)setPlaying:(BOOL)playing {
    self.playBadge.image = [UIImage systemImageNamed:playing ? @"pause.circle.fill" : @"play.circle.fill"];
    self.playBadge.tintColor = playing ? UIColor.systemOrangeColor : UIColor.systemBlueColor;
    self.avatar.layer.borderWidth = playing ? 2 : 0;
    self.avatar.layer.borderColor = UIColor.systemOrangeColor.CGColor;
}

- (void)configure:(NSDictionary *)r sources:(NSArray *)sources {
    NSString *src = r[rSource];
    NSString *number = r[rNumber] ?: @"";
    NSString *name = r[rName] ?: @"";
    if (!CRXSLooksLikePhone(number)) number = @"";            // ID nội bộ của Zalo/Messenger…
    BOOL nameIsNumber = !name.length || [name isEqualToString:r[rNumber] ?: @""] ||
                        (number.length && [CRXSDigits(name) isEqualToString:CRXSDigits(number)]);
    NSString *srcName = CRXSSourceNameIn(sources, src);

    self.nameL.text = !nameIsNumber ? name : (number.length ? number : ([src isEqualToString:@"telephony"] ? @"Không rõ số" : srcName));
    BOOL outgoing = [r[rOutgoing] boolValue];
    UIColor *dirColor = CRXSDirColor(outgoing);
    BOOL showNumberBelow = number.length && !nameIsNumber;
    // Mũi tên + chữ "Đi"/"Đến" có màu: xanh lá = gọi đi, xanh dương = gọi đến
    NSMutableAttributedString *sub = [[NSMutableAttributedString alloc]
        initWithString:outgoing ? @"↗ Đi · " : @"↙ Đến · "
            attributes:@{NSForegroundColorAttributeName: dirColor,
                         NSFontAttributeName: [UIFont systemFontOfSize:self.subL.font.pointSize weight:UIFontWeightSemibold]}];
    [sub appendAttributedString:[[NSAttributedString alloc] initWithString:showNumberBelow ? number : srcName
        attributes:@{NSForegroundColorAttributeName: UIColor.secondaryLabelColor, NSFontAttributeName: self.subL.font}]];
    self.subL.attributedText = sub;

    self.metaNormal = [NSString stringWithFormat:@"%@ - %@", CRXSFormatDuration([r[rDuration] doubleValue]),
                       CRXSFormatSize([r[rSize] unsignedLongLongValue])];
    self.metaL.text = self.metaNormal;
    self.metaL.textColor = UIColor.tertiaryLabelColor;
    self.prog.hidden = YES;
    // Giờ (hôm nay) hoặc ngày + giờ (ngày khác)
    static NSDateFormatter *tf, *df;
    if (!tf) { tf = [NSDateFormatter new]; tf.dateFormat = @"HH:mm"; df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm"; }
    NSDate *d = r[rDate];
    self.timeL.text = [NSCalendar.currentCalendar isDateInToday:d] ? [tf stringFromDate:d] : [df stringFromDate:d];
    self.star.hidden = ![r[rStarred] boolValue];

    // Avatar theo hướng cuộc gọi: gọi đi nền xanh lá, gọi đến nền xanh dương
    self.avatarLetter.hidden = YES; self.avatarIcon.hidden = NO;
    self.avatar.backgroundColor = dirColor;
    self.avatarIcon.image = [UIImage systemImageNamed:outgoing ? @"phone.arrow.up.right.fill" : @"phone.arrow.down.left.fill"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12.5 * CRXSFontScale() weight:UIImageSymbolWeightSemibold]];

    // Icon thật của app (Điện thoại, Zalo, Messenger…)
    UIImage *icon = CRXSAppIcon(src);
    self.srcIcon.image = icon ?: [UIImage systemImageNamed:@"app.fill"];
    self.srcIcon.tintColor = UIColor.systemGrayColor;
}

@end

static NSString *CRXSContactNameForNumber(NSString *num);

#pragma mark - VoIP: số & mở app

#define kZaloBundle @"vn.com.vng.zingalo"

NSString *CRXSContactPhoneForName(NSString *name) {
    if (name.length < 2) return nil;
    @try {
        NSArray *cs = [[CNContactStore new] unifiedContactsMatchingPredicate:[CNContact predicateForContactsMatchingName:name]
                                                                keysToFetch:@[CNContactPhoneNumbersKey] error:nil];
        CNLabeledValue *lv = [cs.firstObject phoneNumbers].firstObject;
        return [lv.value stringValue];
    } @catch (__unused id e) { return nil; }
}

NSString *CRXSVoipIDOf(NSDictionary *r) {
    if ([r[rVoipID] length]) return r[rVoipID];
    NSString *n = r[rNumber];
    return (n.length && !CRXSLooksLikePhone(n)) ? n : nil;   // bản ghi cũ: số chính là ID
}

NSString *CRXSOpenAppTitle(NSDictionary *r) {
    NSString *src = r[rSource];
    if ([src isEqualToString:@"telephony"]) return nil;
    NSString *n = CRXSSourceName(src);
    return [@"Mở " stringByAppendingString:n];
}

static NSString *CRXSIntl(NSString *num) {      // 0912… -> 84912…
    NSString *d = CRXSDigits(num);
    if ([d hasPrefix:@"+"]) d = [d substringFromIndex:1];
    if ([d hasPrefix:@"0"]) d = [@"84" stringByAppendingString:[d substringFromIndex:1]];
    return d;
}

void CRXSOpenInApp(UIViewController *host, NSDictionary *r) {
    NSString *src = r[rSource];
    NSString *num = CRXSLooksLikePhone(r[rNumber]) ? r[rNumber] : nil;
    NSURL *url = nil;
    if ([src isEqualToString:kZaloBundle])
        url = [NSURL URLWithString:num ? [@"https://zalo.me/" stringByAppendingString:CRXSDigits(num)] : @"zalo://"];
    else if ([src isEqualToString:@"net.whatsapp.WhatsApp"] && num)
        url = [NSURL URLWithString:[@"https://wa.me/" stringByAppendingString:CRXSIntl(num)]];
    else if ([src isEqualToString:@"com.viber"] && num)
        url = [NSURL URLWithString:[@"viber://chat?number=%2B" stringByAppendingString:CRXSIntl(num)]];
    else if ([src isEqualToString:@"telephony"] && num)
        url = [NSURL URLWithString:[@"tel://" stringByAppendingString:CRXSDigits(num)]];

    if (url) {
        [UIApplication.sharedApplication openURL:url options:@{} completionHandler:^(BOOL ok) {
            if (!ok && [src isEqualToString:kZaloBundle])
                [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"zalo://"] options:@{} completionHandler:nil];
        }];
        return;
    }
    // Không có link riêng: mở app theo bundle ID
    Class WS = NSClassFromString(@"LSApplicationWorkspace");
    id ws = ((id (*)(id, SEL))objc_msgSend)(WS, NSSelectorFromString(@"defaultWorkspace"));
    ((BOOL (*)(id, SEL, NSString *))objc_msgSend)(ws, NSSelectorFromString(@"openApplicationWithBundleID:"), src);
}

void CRXSAssignNumber(UIViewController *host, NSDictionary *r, void (^done)(NSString *)) {
    NSString *name = r[rName];
    NSString *suggest = CRXSLooksLikePhone(r[rNumber]) ? r[rNumber] : CRXSContactPhoneForName(name);
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Gắn số điện thoại"
        message:[r[rSource] isEqualToString:@"telephony"] ? @"Nhập số cho bản ghi này."
              : [NSString stringWithFormat:@"%@ (%@)\nÁp dụng cho mọi cuộc gọi của người này, kể cả sau này.", name ?: @"", CRXSSourceName(r[rSource])]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.keyboardType = UIKeyboardTypePhonePad;
        f.placeholder = @"0912 345 678";
        f.text = suggest;
        f.clearButtonMode = UITextFieldViewModeAlways;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSString *num = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] ?: @"";
        NSString *src = r[rSource], *vid = CRXSVoipIDOf(r);
        NSMutableArray *idx = CRXSLoadIndex();
        if ([src isEqualToString:@"telephony"]) {      // cuộc gọi SIM: chỉ sửa đúng bản ghi này
            NSString *nm = num.length ? CRXSContactNameForNumber(num) : nil;
            for (NSMutableDictionary *d in idx) if ([d[rID] isEqual:r[rID]]) {
                d[rNumber] = num;
                d[rName] = nm.length ? nm : num;
            }
            CRXSSaveIndex(idx);
            if (done) done(num);
            return;
        }
        // 1) cập nhật mọi bản ghi của cùng người (cùng ID hoặc cùng tên + cùng app)
        for (NSMutableDictionary *d in idx) {
            if (![d[rSource] isEqualToString:src]) continue;
            NSString *dvid = CRXSVoipIDOf(d);
            BOOL same = (vid.length && [dvid isEqualToString:vid]) || (name.length && [d[rName] isEqualToString:name]);
            if (!same) continue;
            if (dvid.length && ![d[rVoipID] length]) d[rVoipID] = dvid;
            d[rNumber] = num;
        }
        CRXSSaveIndex(idx);
        // 2) nhớ cho các cuộc gọi sau
        NSMutableDictionary *p = [CRXSPrefs() mutableCopy];
        NSMutableDictionary *map = [p[kVoipNumbers] mutableCopy] ?: [NSMutableDictionary dictionary];
        if (vid.length) map[[NSString stringWithFormat:@"%@|%@", src, vid]] = num;
        if (name.length) map[[NSString stringWithFormat:@"%@|%@", src, name]] = num;
        p[kVoipNumbers] = map;
        CRXSSavePrefs(p);
        if (done) done(num);
    }]];
    [host presentViewController:a animated:YES completion:nil];
}

#pragma mark - Bổ sung số cho bản ghi cũ (từ Lịch sử cuộc gọi)

static NSString *CRXSContactNameForNumber(NSString *num) {
    @try {
        NSArray *keys = @[[CNContactFormatter descriptorForRequiredKeysForStyle:CNContactFormatterStyleFullName]];
        NSArray *cs = [[CNContactStore new] unifiedContactsMatchingPredicate:
                       [CNContact predicateForContactsMatchingPhoneNumber:[CNPhoneNumber phoneNumberWithStringValue:num]]
                                                                keysToFetch:keys error:nil];
        return cs.count ? [CNContactFormatter stringFromContact:cs.firstObject style:CNContactFormatterStyleFullName] : nil;
    } @catch (__unused id e) { return nil; }
}

// Trả về số bản ghi đã sửa
static NSUInteger CRXSBackfillNumbers(void) {
    NSMutableArray *idx = CRXSLoadIndex();
    NSMutableArray *todo = [NSMutableArray array];
    for (NSMutableDictionary *r in idx)
        if ([r[rSource] isEqualToString:@"telephony"] && !CRXSLooksLikePhone(r[rNumber])) [todo addObject:r];
    if (!todo.count) return 0;

    sqlite3 *db = NULL;
    if (sqlite3_open_v2("/var/mobile/Library/CallHistoryDB/CallHistory.storedata", &db, SQLITE_OPEN_READONLY, NULL) != SQLITE_OK) {
        if (db) sqlite3_close(db);
        return 0;
    }
    sqlite3_stmt *st = NULL;
    const char *sql = "SELECT ZADDRESS, ZORIGINATED FROM ZCALLRECORD WHERE ZDATE BETWEEN ?1 - 240 AND ?1 + 30 "
                      "ORDER BY ABS(ZDATE - ?1) LIMIT 1";
    NSUInteger fixed = 0;
    if (sqlite3_prepare_v2(db, sql, -1, &st, NULL) == SQLITE_OK) {
        for (NSMutableDictionary *r in todo) {
            sqlite3_reset(st);
            sqlite3_bind_double(st, 1, [r[rDate] timeIntervalSinceReferenceDate]);
            if (sqlite3_step(st) != SQLITE_ROW) continue;
            const char *addr = (const char *)sqlite3_column_text(st, 0);
            if (!addr || !*addr) continue;
            NSString *num = @(addr);
            r[rNumber] = num;
            if (sqlite3_column_type(st, 1) != SQLITE_NULL) r[rOutgoing] = @(sqlite3_column_int(st, 1) != 0);
            NSString *nm = CRXSContactNameForNumber(num);
            if (nm.length) r[rName] = nm;
            else if (![r[rName] length] || !CRXSLooksLikePhone(r[rName])) r[rName] = num;
            fixed++;
        }
        sqlite3_finalize(st);
    }
    sqlite3_close(db);
    if (fixed) CRXSSaveIndex(idx);
    return fixed;
}

#pragma mark - Một người

NSString *CRXSPersonKey(NSDictionary *r) {
    if (CRXSLooksLikePhone(r[rNumber])) return [@"tel:" stringByAppendingString:CRXSDigits(r[rNumber])];
    NSString *vid = CRXSVoipIDOf(r);
    if (vid.length) return [NSString stringWithFormat:@"%@|%@", r[rSource], vid];
    if ([r[rName] length]) return [NSString stringWithFormat:@"%@|n:%@", r[rSource], r[rName]];
    return [@"id:" stringByAppendingString:r[rID] ?: @""];
}

#pragma mark - Chia sẻ

static NSURL *CRXSShareCopy(NSDictionary *r) {
    NSString *src = [CRXS_REC_DIR stringByAppendingPathComponent:r[rFile] ?: @""];
    if (![NSFileManager.defaultManager fileExistsAtPath:src]) return nil;
    NSString *who = [r[rName] length] ? r[rName] : ([r[rNumber] length] ? r[rNumber] : @"GhiAm");
    NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|\n\r\t"];
    who = [[who componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
    if (who.length > 40) who = [who substringToIndex:40];
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"yyyyMMdd_HHmm";
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"share"];
    [NSFileManager.defaultManager removeItemAtPath:dir error:nil];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *dst = [dir stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"%@_%@.m4a", who, [df stringFromDate:r[rDate]] ?: @"call"]];
    if (![NSFileManager.defaultManager copyItemAtPath:src toPath:dst error:nil]) return nil;
    return [NSURL fileURLWithPath:dst];
}

extern void CRXSAppBreadcrumb(NSString *msg);

// Tự cung cấp tiêu đề + icon cho bảng chia sẻ để iOS không phải tự dựng icon tài liệu
// (log cho thấy app văng trong MobileIcons/CoreImage lúc dựng icon đó)
@interface CRXSShareItem : NSObject <UIActivityItemSource>
@property (nonatomic, strong) NSURL *url;
@end

@implementation CRXSShareItem
- (id)activityViewControllerPlaceholderItem:(UIActivityViewController *)a { return self.url; }
- (id)activityViewController:(UIActivityViewController *)a itemForActivityType:(UIActivityType)t { return self.url; }
- (NSString *)activityViewController:(UIActivityViewController *)a subjectForActivityType:(UIActivityType)t {
    return self.url.lastPathComponent.stringByDeletingPathExtension;
}
- (NSString *)activityViewController:(UIActivityViewController *)a dataTypeIdentifierForActivityType:(UIActivityType)t {
    return @"public.mpeg-4-audio";
}
- (LPLinkMetadata *)activityViewControllerLinkMetadata:(UIActivityViewController *)a {
    LPLinkMetadata *m = [LPLinkMetadata new];
    m.title = self.url.lastPathComponent;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(120, 120)];
    UIImage *icon = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor colorWithRed:0.78 green:0.18 blue:0.2 alpha:1] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 120, 120) cornerRadius:27] fill];
        UIImage *w = [[UIImage systemImageNamed:@"waveform" withConfiguration:
                       [UIImageSymbolConfiguration configurationWithPointSize:56 weight:UIImageSymbolWeightBold]]
                      imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        [w drawInRect:CGRectMake((120 - w.size.width) / 2, (120 - w.size.height) / 2, w.size.width, w.size.height)];
    }];
    m.iconProvider = [[NSItemProvider alloc] initWithObject:icon];
    m.imageProvider = [[NSItemProvider alloc] initWithObject:icon];
    return m;
}
@end


static NSURL *CRXSCopyToDocuments(NSURL *u) {
    NSString *dir = @"/var/mobile/Documents/GhiAmXS";
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *dst = [dir stringByAppendingPathComponent:u.lastPathComponent];
    [NSFileManager.defaultManager removeItemAtPath:dst error:nil];
    return [NSFileManager.defaultManager copyItemAtPath:u.path toPath:dst error:nil] ? [NSURL fileURLWithPath:dst] : nil;
}

void CRXSShareRecord(UIViewController *host, NSDictionary *r, UIView *sourceView, UIBarButtonItem *barItem) {
    NSURL *u = CRXSShareCopy(r);
    if (!u) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không tìm thấy file"
                                                                   message:@"File ghi âm đã bị xoá hoặc bị lỗi."
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [host presentViewController:a animated:YES completion:nil];
        return;
    }
    UIView *anchor = sourceView ?: host.view;
    UIAlertController *sh = [UIAlertController alertControllerWithTitle:u.lastPathComponent message:nil
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    [sh addAction:[UIAlertAction actionWithTitle:@"Chia sẻ (Zalo, Messenger, AirDrop…)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        // Bảng chia sẻ do SpringBoard mở (trong app bị iOS làm văng ở MobileIcons)
        NSURL *d = CRXSCopyToDocuments(u);
        CRXSAppBreadcrumb(@"share: qua SpringBoard");
        [@{ @"path": (d ?: u).path } writeToFile:CRXS_SHARE_REQ atomically:YES];
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(CRXS_N_SHARE), NULL, NULL, YES);
    }]];
    [sh addAction:[UIAlertAction actionWithTitle:@"Chia sẻ trong app (có thể văng)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        CRXSAppBreadcrumb(@"share: UIActivityViewController");
        @try {
            CRXSShareItem *item = [CRXSShareItem new];
            item.url = u;
            UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[item] applicationActivities:nil];
            av.popoverPresentationController.sourceView = anchor;
            if (barItem) av.popoverPresentationController.barButtonItem = barItem;
            [host presentViewController:av animated:YES completion:nil];
        } @catch (NSException *e) { CRXSAppBreadcrumb([@"share lỗi: " stringByAppendingString:e.reason ?: @"?"]); }
    }]];
    [sh addAction:[UIAlertAction actionWithTitle:@"Lưu vào Tệp" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        CRXSAppBreadcrumb(@"share: document picker");
        UIDocumentPickerViewController *dp = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[u] asCopy:YES];
        [host presentViewController:dp animated:YES completion:nil];
    }]];
    [sh addAction:[UIAlertAction actionWithTitle:@"Mở trong Filza" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSURL *d = CRXSCopyToDocuments(u);
        NSURL *fz = d ? [NSURL URLWithString:[@"filza://view" stringByAppendingString:
                         [d.path stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLPathAllowedCharacterSet]]] : nil;
        [UIApplication.sharedApplication openURL:fz options:@{} completionHandler:^(BOOL ok) {
            if (ok) return;
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Đã chép file"
                message:@"File nằm ở /var/mobile/Documents/GhiAmXS. Mở Filza để gửi qua Zalo, Messenger…"
                preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [host presentViewController:a animated:YES completion:nil];
        }];
    }]];
    [sh addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sh.popoverPresentationController.sourceView = anchor;
    if (barItem) sh.popoverPresentationController.barButtonItem = barItem;
    [host presentViewController:sh animated:YES completion:nil];
}

#pragma mark - Flow (mục xếp hàng, căn giữa)

@interface CRXSFlowView : UIView
@property (nonatomic) CGFloat spacing, lineSpacing;
- (CGFloat)heightForWidth:(CGFloat)w;
@end

@implementation CRXSFlowView

- (NSArray<NSArray<UIView *> *> *)linesForWidth:(CGFloat)w {
    NSMutableArray *lines = [NSMutableArray array];
    NSMutableArray *cur = [NSMutableArray array];
    CGFloat x = 0;
    for (UIView *v in self.subviews) {
        CGSize sz = [v sizeThatFits:CGSizeMake(w, CGFLOAT_MAX)];
        sz.width = MIN(sz.width, w);
        if (cur.count && x + sz.width > w) { [lines addObject:cur]; cur = [NSMutableArray array]; x = 0; }
        [cur addObject:v];
        x += sz.width + self.spacing;
    }
    if (cur.count) [lines addObject:cur];
    return lines;
}

- (CGFloat)heightForWidth:(CGFloat)w {
    CGFloat h = 0;
    for (NSArray *line in [self linesForWidth:w]) {
        CGFloat lh = 0;
        for (UIView *v in line) lh = MAX(lh, [v sizeThatFits:CGSizeMake(w, CGFLOAT_MAX)].height);
        h += lh + (h > 0 ? self.lineSpacing : 0);
    }
    return h;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, y = 0;
    for (NSArray *line in [self linesForWidth:w]) {
        CGFloat total = 0, lh = 0;
        NSMutableArray *sizes = [NSMutableArray array];
        for (UIView *v in line) {
            CGSize sz = [v sizeThatFits:CGSizeMake(w, CGFLOAT_MAX)];
            sz.width = MIN(sz.width, w);
            [sizes addObject:[NSValue valueWithCGSize:sz]];
            total += sz.width; lh = MAX(lh, sz.height);
        }
        total += self.spacing * (line.count - 1);
        CGFloat x = floor((w - total) / 2);
        for (NSUInteger i = 0; i < line.count; i++) {
            CGSize sz = [sizes[i] CGSizeValue];
            ((UIView *)line[i]).frame = CGRectMake(x, y + (lh - sz.height) / 2, sz.width, sz.height);
            x += sz.width + self.spacing;
        }
        y += lh + self.lineSpacing;
    }
}

@end

#pragma mark - List

@interface CRXSListViewController () <UISearchResultsUpdating, UISearchBarDelegate, AVAudioPlayerDelegate>
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *all;
@property (nonatomic, strong) NSArray<NSString *> *sectionTitles;
@property (nonatomic, strong) NSArray<NSArray<NSMutableDictionary *> *> *sections;
@property (nonatomic, strong) UISearchController *search;
@property (nonatomic, strong) UILabel *headerLabel;
@property (nonatomic, strong) NSArray<NSMutableDictionary *> *sources;
@property (nonatomic, copy)   NSString *filterKey;     // "all", "star" hoặc id nguồn
@property (nonatomic, strong) CRXSFlowView *chipFlow;
@property (nonatomic, strong) UIView *headerView;
@property (nonatomic, strong) NSDate *rangeStart, *rangeEnd;   // lọc thời gian [start, end); nil = mọi ngày
@property (nonatomic, copy)   NSString *rangeTitle;
@property (nonatomic, assign) NSInteger dirFilter;            // 0 tất cả, 1 gọi đến, 2 gọi đi
@property (nonatomic, strong) UISearchBar *searchBar;          // nằm ngay dưới các mục Tất cả | Điện thoại | …
@property (nonatomic, assign) NSInteger rangeKind;            // 0 không, 1 ngày, 2 tháng, 3 năm, 4 hôm nay
@property (nonatomic, strong) UIView *divider;                 // kẻ ngăn hàng app với phần dưới
@property (nonatomic, strong) NSArray<UIButton *> *dirBtns;    // Tất cả | Gọi đi | Gọi đến
@property (nonatomic, strong) NSArray<UIButton *> *timeBtns;   // Ngày | Tháng | Năm | Hôm nay
@property (nonatomic, strong) UIButton *selAllBtn;             // chế độ chọn: Chọn tất cả
@property (nonatomic, strong) UILabel *selCountL;
@property (nonatomic, strong) UILabel *selHintL;
@property (nonatomic, strong) NSArray<UIButton *> *selBtns;    // Hôm nay | Hôm qua | 7 ngày qua | Chọn khoảng…
@property (nonatomic, strong) AVAudioPlayer *player;        // phát nhanh ngay trong danh sách
@property (nonatomic, copy)   NSString *playingID;
@property (nonatomic, strong) NSTimer *progTimer;        // nil = mọi ngày
@end

static void CRXSUpdatedCB(CFNotificationCenterRef c, void *observer, CFStringRef n, const void *o, CFDictionaryRef u) {
    CRXSListViewController *vc = (__bridge CRXSListViewController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{ [vc performSelector:@selector(reload)]; });
}

@implementation CRXSListViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Ghi âm XS";
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 62;
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 62, 0, 0);
    self.tableView.sectionHeaderHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedSectionHeaderHeight = 30;
    self.tableView.sectionHeaderTopPadding = 2;
    self.tableView.allowsMultipleSelectionDuringEditing = YES;
    // reuse id kèm cỡ chữ: đổi cỡ chữ là tạo cell mới đúng kích thước

    self.navigationItem.leftBarButtonItem = self.editButtonItem;
    [self restoreRightItems];

    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

    self.filterKey = @"all";
    [self buildHeader];

    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge void *)self,
                                    CRXSUpdatedCB, CFSTR(CRXS_N_UPDATED), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge void *)self,
                                    CRXSUpdatedCB, CFSTR(CRXS_N_PREFS), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reload]; }

- (void)reload {
    static BOOL backfilled = NO;
    if (!backfilled) {
        backfilled = YES;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            if (CRXSBackfillNumbers()) dispatch_async(dispatch_get_main_queue(), ^{ [self reload]; });
        });
        CRXSBackupPending(NO, nil);   // gửi lại các bản sao lưu bị lỗi trước đó
    }
    self.all = CRXSLoadIndex();
    [self.all sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[rDate] compare:a[rDate]]; }];
    self.sources = CRXSSources(CRXSPrefs());
    BOOL known = [self.filterKey isEqualToString:@"all"] || [self.filterKey isEqualToString:@"star"];
    for (NSDictionary *src in self.sources) if ([src[sID] isEqualToString:self.filterKey]) known = YES;
    if (!known) self.filterKey = @"all";
    [self rebuildChips];
    [self applyFilter];
    [self.refreshControl endRefreshing];
}

- (void)applyFilter {
    NSString *q = [self.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].lowercaseString;
    NSString *fk = self.filterKey;
    unsigned long long total = 0; NSUInteger count = 0, nIn = 0, nOut = 0;
    NSString *qDigits = CRXSDigits(q);

    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDateFormatter *df = [NSDateFormatter new];
    df.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    df.dateFormat = @"EEEE, dd/MM/yyyy";

    NSMutableArray *titles = [NSMutableArray array], *secs = [NSMutableArray array];
    NSDate *curDay = nil;
    for (NSMutableDictionary *r in self.all) {
        if ([fk isEqualToString:@"star"]) { if (![r[rStarred] boolValue]) continue; }
        else if (![fk isEqualToString:@"all"] && ![r[rSource] isEqualToString:fk]) continue;
        if (q.length) {
            NSString *hay = [NSString stringWithFormat:@"%@ %@ %@ %@", r[rName], r[rNumber], r[rNote],
                             CRXSSourceNameIn(self.sources, r[rSource])].lowercaseString;
            BOOL hit = [hay containsString:q] ||
                       (qDigits.length >= 3 && [CRXSDigits(r[rNumber]) containsString:qDigits]);
            if (!hit) continue;
        }
        if (self.dirFilter == 1 && [r[rOutgoing] boolValue]) continue;
        if (self.dirFilter == 2 && ![r[rOutgoing] boolValue]) continue;
        NSDate *when = r[rDate];
        if (self.rangeStart && ([when compare:self.rangeStart] == NSOrderedAscending ||
                                [when compare:self.rangeEnd] != NSOrderedAscending)) continue;
        NSDate *day = [cal startOfDayForDate:when];
        if (!curDay || ![day isEqualToDate:curDay]) {
            curDay = day;
            NSString *t = [cal isDateInToday:day] ? @"Hôm nay" : [cal isDateInYesterday:day] ? @"Hôm qua" : [df stringFromDate:day];
            [titles addObject:t];
            [secs addObject:[NSMutableArray array]];
        }
        [secs.lastObject addObject:r];
        total += [r[rSize] unsignedLongLongValue]; count++;
        if ([r[rOutgoing] boolValue]) nOut++; else nIn++;
    }
    NSMutableAttributedString *ht = [[NSMutableAttributedString alloc]
        initWithString:[NSString stringWithFormat:@"%lu bản ghi - %@  ", (unsigned long)count, CRXSFormatSize(total)]];
    [ht appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"↙ %lu đến", (unsigned long)nIn]
        attributes:@{NSForegroundColorAttributeName: CRXSDirColor(NO)}]];
    [ht appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
    [ht appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"↗ %lu đi", (unsigned long)nOut]
        attributes:@{NSForegroundColorAttributeName: CRXSDirColor(YES)}]];
    self.headerLabel.attributedText = ht;
    if (count == 0 && (self.rangeStart || self.dirFilter || q.length)) self.headerLabel.text = @"Không có bản ghi phù hợp";
    self.sectionTitles = titles;
    self.sections = secs;
    [self.tableView reloadData];
    [self updateSelectionUI];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)sc { [self applyFilter]; }
- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)t { [self applyFilter]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)sb { [sb resignFirstResponder]; }
- (void)searchBarTextDidBeginEditing:(UISearchBar *)sb { [sb setShowsCancelButton:YES animated:YES]; }
- (void)searchBarTextDidEndEditing:(UISearchBar *)sb { [sb setShowsCancelButton:NO animated:YES]; }
- (void)searchBarCancelButtonClicked:(UISearchBar *)sb { sb.text = @""; [sb resignFirstResponder]; [self applyFilter]; }

#pragma mark - Thanh mục: Tất cả | Điện thoại | Zalo | Messenger | … | ★ | +

// Nút vuông bo góc cùng kiểu với các mục (xám, chữ xanh; chọn thì tô màu)
static void CRXSStyleSquare(UIButton *b, NSString *title, NSString *symbol, UIColor *iconColor, BOOL on, UIColor *onColor) {
    double fs = MIN(CRXSFontScale(), 1.25);
    UIButtonConfiguration *cfg = on ? [UIButtonConfiguration filledButtonConfiguration] : [UIButtonConfiguration grayButtonConfiguration];
    cfg.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    cfg.background.cornerRadius = 5;
    if (on) cfg.baseBackgroundColor = onColor ?: UIColor.systemBlueColor;
    cfg.baseForegroundColor = on ? UIColor.whiteColor : UIColor.systemBlueColor;
    cfg.title = title;
    if (symbol) {
        UIImage *img = [UIImage systemImageNamed:symbol];
        if (iconColor && !on) img = [img imageWithTintColor:iconColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        cfg.image = img;
    }
    cfg.imagePadding = 4;
    cfg.contentInsets = NSDirectionalEdgeInsetsMake(4, 4, 4, 4);
    cfg.titleLineBreakMode = NSLineBreakByTruncatingTail;
    cfg.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:12 * fs weight:UIImageSymbolWeightSemibold];
    cfg.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
        NSMutableDictionary *m = [a mutableCopy];
        m[NSFontAttributeName] = [UIFont systemFontOfSize:13 * fs weight:UIFontWeightSemibold];
        return m;
    };
    b.configuration = cfg;
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
}

- (NSArray<UIButton *> *)makeButtons:(NSUInteger)n action:(SEL)sel {
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger i = 0; i < n; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.tag = (NSInteger)i;
        [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
        [self.headerView addSubview:b];
        [out addObject:b];
    }
    return out;
}

- (void)buildHeader {
    self.headerView = [UIView new];
    self.chipFlow = [CRXSFlowView new];
    self.chipFlow.spacing = 6;
    self.chipFlow.lineSpacing = 6;
    [self.headerView addSubview:self.chipFlow];

    self.divider = [UIView new];
    self.divider.backgroundColor = UIColor.separatorColor;
    [self.headerView addSubview:self.divider];

    self.dirBtns = [self makeButtons:3 action:@selector(dirTapped:)];
    self.timeBtns = [self makeButtons:4 action:@selector(timeTapped:)];

    self.searchBar = [UISearchBar new];
    self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.searchBar.placeholder = @"Tìm tên, số, ghi chú";
    self.searchBar.delegate = self;
    self.searchBar.returnKeyType = UIReturnKeySearch;
    self.searchBar.searchTextField.layer.cornerRadius = 6;
    self.searchBar.searchTextField.clipsToBounds = YES;
    [self.headerView addSubview:self.searchBar];

    // ---- chế độ chọn để xoá ----
    self.selAllBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.selAllBtn addTarget:self action:@selector(selectAllTapped) forControlEvents:UIControlEventTouchUpInside];
    self.selCountL = [UILabel new];
    self.selCountL.textColor = UIColor.secondaryLabelColor;
    self.selCountL.textAlignment = NSTextAlignmentRight;
    self.selHintL = [UILabel new];
    self.selHintL.text = @"Chọn nhanh theo thời gian";
    self.selHintL.textColor = UIColor.secondaryLabelColor;
    [self.headerView addSubview:self.selAllBtn];
    [self.headerView addSubview:self.selCountL];
    [self.headerView addSubview:self.selHintL];
    self.selBtns = [self makeButtons:4 action:@selector(quickSelectTapped:)];

    self.headerLabel = [UILabel new];
    self.headerLabel.textAlignment = NSTextAlignmentCenter;
    self.headerLabel.textColor = UIColor.secondaryLabelColor;
    [self.headerView addSubview:self.headerLabel];
    [self refreshFilterButtons];
    self.tableView.tableHeaderView = self.headerView;
}

- (void)refreshFilterButtons {
    NSArray *dirTitles = @[@"Tất cả", @"Gọi đi", @"Gọi đến"];
    NSArray *dirIcons = @[@"list.bullet", @"phone.arrow.up.right", @"phone.arrow.down.left"];
    NSArray *dirColors = @[UIColor.systemBlueColor, CRXSDirColor(YES), CRXSDirColor(NO)];
    NSInteger dirIdx = self.dirFilter == 2 ? 1 : (self.dirFilter == 1 ? 2 : 0);
    for (NSUInteger i = 0; i < 3; i++)
        CRXSStyleSquare(self.dirBtns[i], dirTitles[i], dirIcons[i], i ? dirColors[i] : nil, (NSInteger)i == dirIdx, UIColor.systemBlueColor);

    NSArray *timeTitles = @[@"Ngày", @"Tháng", @"Năm", @"Hôm nay"];
    for (NSUInteger i = 0; i < 4; i++) {
        BOOL on = self.rangeKind == (NSInteger)i + 1;
        NSString *t = on && i < 3 && self.rangeTitle ? self.rangeTitle : timeTitles[i];
        CRXSStyleSquare(self.timeBtns[i], t, i < 3 ? @"calendar" : nil, nil, on, UIColor.systemBlueColor);
    }
    NSArray *selTitles = @[@"Hôm nay", @"Hôm qua", @"7 ngày qua", @"Chọn khoảng…"];
    for (NSUInteger i = 0; i < 4; i++)
        CRXSStyleSquare(self.selBtns[i], selTitles[i], i == 3 ? @"clock.arrow.circlepath" : nil, nil, NO, nil);
    [self updateSelectionUI];
}

// Tính lại chiều cao header khi số mục / độ rộng / chế độ thay đổi
- (void)layoutHeader {
    CGFloat W = self.tableView.bounds.size.width;
    if (W <= 0) return;
    double fs = CRXSFontScale();
    self.headerLabel.font = [UIFont systemFontOfSize:13 * fs weight:UIFontWeightMedium];
    CGFloat inner = W - 24;
    CGFloat y = 6;
    CGFloat fh = [self.chipFlow heightForWidth:inner];
    self.chipFlow.frame = CGRectMake(12, y, inner, fh);
    [self.chipFlow setNeedsLayout];
    y += fh + 4;
    self.divider.frame = CGRectMake(12, y, inner, 1.0 / UIScreen.mainScreen.scale);
    y += 9;

    CGFloat rowH = round(32 * MIN(fs, 1.25)), gap = 6;
    BOOL edit = self.editing;
    for (UIView *v in self.dirBtns) v.hidden = edit;
    for (UIView *v in self.timeBtns) v.hidden = edit;
    self.searchBar.hidden = edit;
    for (UIView *v in self.selBtns) v.hidden = !edit;
    self.selAllBtn.hidden = self.selCountL.hidden = self.selHintL.hidden = !edit;

    // Mọi nút cùng một cỡ (chia 4 cột), hàng ít nút hơn thì căn giữa cho cân 2 bên.
    // y truyền vào làm tham số: block chép giá trị biến lúc tạo nên không được dùng y bên ngoài.
    const CGFloat cellW = floor((inner - gap * 3) / 4);
    void (^rowOf)(NSArray<UIButton *> *, CGFloat) = ^(NSArray<UIButton *> *bs, CGFloat rowY) {
        CGFloat total = cellW * bs.count + gap * (bs.count - 1);
        CGFloat x0 = 12 + floor((inner - total) / 2);
        for (NSUInteger i = 0; i < bs.count; i++) bs[i].frame = CGRectMake(x0 + i * (cellW + gap), rowY, cellW, rowH);
    };
    if (!edit) {
        rowOf(self.dirBtns, y);  y += rowH + gap;
        rowOf(self.timeBtns, y); y += rowH + 2;
        self.searchBar.frame = CGRectMake(4, y, W - 8, 44);
        y += 44 + 2;
    } else {
        CGFloat ah = round(40 * MIN(fs, 1.25));
        self.selAllBtn.frame = CGRectMake(12, y, inner, ah);
        self.selCountL.font = [UIFont monospacedDigitSystemFontOfSize:12.5 * MIN(fs, 1.25) weight:UIFontWeightRegular];
        self.selCountL.frame = CGRectMake(12, y, inner - 12, ah);
        y += ah + 8;
        self.selHintL.font = [UIFont systemFontOfSize:12 * MIN(fs, 1.25)];
        self.selHintL.frame = CGRectMake(14, y, inner, 16);
        y += 20;
        rowOf(self.selBtns, y); y += rowH + 8;
    }
    CGFloat lh = ceil(self.headerLabel.font.lineHeight) + 4;
    self.headerLabel.frame = CGRectMake(0, y, W, lh);
    CGFloat H = y + lh + 2;
    if (fabs(self.headerView.frame.size.height - H) > 0.5 || fabs(self.headerView.frame.size.width - W) > 0.5) {
        self.headerView.frame = CGRectMake(0, 0, W, H);
        self.tableView.tableHeaderView = self.headerView;
    }
}

- (void)dirTapped:(UIButton *)b {
    self.dirFilter = b.tag == 1 ? 2 : (b.tag == 2 ? 1 : 0);   // 1 = gọi đến, 2 = gọi đi
    [self refreshFilterButtons];
    [self applyFilter];
}

- (void)timeTapped:(UIButton *)b {
    NSInteger kind = b.tag + 1;
    if (self.rangeKind == kind) { [self applyRangeFrom:nil to:nil kind:0 title:nil]; return; }   // bấm lại = bỏ lọc
    switch (kind) {
        case 1: [self openCalendar]; break;
        case 2: [self pickPeriod:NSCalendarUnitMonth]; break;
        case 3: [self pickPeriod:NSCalendarUnitYear]; break;
        default: {
            NSDate *start = nil; NSTimeInterval len = 0;
            [NSCalendar.currentCalendar rangeOfUnit:NSCalendarUnitDay startDate:&start interval:&len forDate:[NSDate date]];
            [self applyRangeFrom:start to:[start dateByAddingTimeInterval:len] kind:4 title:@"Hôm nay"];
        }
    }
}

#pragma mark - Lọc thời gian: ngày / tháng / năm

- (void)applyRangeFrom:(NSDate *)start to:(NSDate *)end kind:(NSInteger)kind title:(NSString *)title {
    self.rangeStart = start; self.rangeEnd = end;
    self.rangeKind = start ? kind : 0;
    self.rangeTitle = start ? title : nil;
    [self restoreRightItems];
    [self refreshFilterButtons];
    [self applyFilter];
    if (start && self.sections.count)
        [self.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]
                              atScrollPosition:UITableViewScrollPositionTop animated:YES];
}

- (void)filterUnit:(NSCalendarUnit)unit containing:(NSDate *)d {
    NSDate *start = nil; NSTimeInterval len = 0;
    [NSCalendar.currentCalendar rangeOfUnit:unit startDate:&start interval:&len forDate:d];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = unit == NSCalendarUnitYear ? @"yyyy" : (unit == NSCalendarUnitMonth ? @"MM/yyyy" : @"dd/MM");
    NSInteger kind = unit == NSCalendarUnitYear ? 3 : (unit == NSCalendarUnitMonth ? 2 : 1);
    [self applyRangeFrom:start to:[start dateByAddingTimeInterval:len] kind:kind title:[f stringFromDate:start]];
}

// Danh sách các tháng / năm có bản ghi (kèm số cuộc) để chọn
- (void)pickPeriod:(NSCalendarUnit)unit {
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = unit == NSCalendarUnitYear ? @"yyyy" : @"MM/yyyy";
    NSMutableDictionary<NSDate *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    for (NSDictionary *r in [self recordsForCurrentChip]) {
        NSDate *start = nil;
        [cal rangeOfUnit:unit startDate:&start interval:NULL forDate:r[rDate]];
        if (start) counts[start] = @(counts[start].integerValue + 1);
    }
    NSString *what = unit == NSCalendarUnitYear ? @"năm" : @"tháng";
    UIAlertController *sh = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Chọn %@", what]
        message:counts.count ? nil : @"Chưa có bản ghi nào" preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *keys = [counts.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSDate *a, NSDate *b) { return [b compare:a]; }];
    for (NSDate *k in [keys subarrayWithRange:NSMakeRange(0, MIN(keys.count, (NSUInteger)36))]) {
        NSString *label = [NSString stringWithFormat:@"%@ %@", unit == NSCalendarUnitYear ? @"Năm" : @"Tháng", [f stringFromDate:k]];
        [sh addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ — %ld cuộc", label, (long)counts[k].integerValue]
                                               style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [self filterUnit:unit containing:k];
        }]];
    }
    [sh addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sh.popoverPresentationController.sourceView = self.timeBtns[unit == NSCalendarUnitYear ? 2 : 1];
    [self presentViewController:sh animated:YES completion:nil];
}

#pragma mark - Chế độ chọn để xoá

- (NSArray<NSIndexPath *> *)indexPathsWhere:(BOOL (^)(NSDictionary *r))pred {
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger s = 0; s < self.sections.count; s++)
        for (NSUInteger i = 0; i < self.sections[s].count; i++)
            if (!pred || pred(self.sections[s][i])) [out addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:(NSInteger)s]];
    return out;
}

// Chọn các dòng khớp; nếu tất cả đã được chọn thì bỏ chọn (bấm lần 2 để huỷ)
- (void)toggleSelect:(NSArray<NSIndexPath *> *)ips {
    if (!ips.count) return;
    NSSet *selected = [NSSet setWithArray:self.tableView.indexPathsForSelectedRows ?: @[]];
    BOOL allOn = YES;
    for (NSIndexPath *ip in ips) if (![selected containsObject:ip]) { allOn = NO; break; }
    for (NSIndexPath *ip in ips) {
        if (allOn) [self.tableView deselectRowAtIndexPath:ip animated:NO];
        else [self.tableView selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
    }
    [self updateSelectionUI];
}

- (void)selectAllTapped { [self toggleSelect:[self indexPathsWhere:nil]]; }

- (void)quickSelectTapped:(UIButton *)b {
    NSCalendar *cal = NSCalendar.currentCalendar;
    if (b.tag == 3) { [self pickOlderThan]; return; }
    NSDate *today = [cal startOfDayForDate:[NSDate date]];
    NSDate *from = b.tag == 1 ? [cal dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:today options:0]
                 : b.tag == 2 ? [cal dateByAddingUnit:NSCalendarUnitDay value:-6 toDate:today options:0] : today;
    NSDate *to = b.tag == 1 ? today : [cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:today options:0];
    [self toggleSelect:[self indexPathsWhere:^BOOL(NSDictionary *r) {
        NSDate *d = r[rDate];
        return [d compare:from] != NSOrderedAscending && [d compare:to] == NSOrderedAscending;
    }]];
}

// Bảng chọn "cũ hơn N ngày": mốc 30 ngày một, đến 720 ngày (2 năm), kèm số bản ghi
- (void)pickOlderThan {
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDate *today = [cal startOfDayForDate:[NSDate date]];
    NSArray *ips = [self indexPathsWhere:nil];
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.secondarySystemBackgroundColor;
    UILabel *title = [UILabel new];
    title.text = @"Chọn bản ghi cũ hơn…";
    title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    UILabel *hint = [UILabel new];
    hint.text = @"Chạm một mốc để chọn mọi bản ghi cũ hơn mốc đó";
    hint.font = [UIFont systemFontOfSize:13];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.numberOfLines = 0;
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[title, hint]];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 6;
    __weak typeof(self) ws = self;
    __weak UIViewController *wvc = vc;
    for (int y = 0; y < 2; y++) {
        UILabel *yl = [UILabel new];
        yl.text = y ? @"Năm thứ 2" : @"Năm đầu";
        yl.font = [UIFont systemFontOfSize:12];
        yl.textColor = UIColor.secondaryLabelColor;
        [st addArrangedSubview:yl];
        [st setCustomSpacing:4 afterView:yl];
        for (int row = 0; row < 3; row++) {
            UIStackView *line = [UIStackView new];
            line.distribution = UIStackViewDistributionFillEqually;
            line.spacing = 6;
            for (int col = 0; col < 4; col++) {
                NSInteger days = (y * 12 + row * 4 + col + 1) * 30;
                NSDate *cut = [cal dateByAddingUnit:NSCalendarUnitDay value:-days toDate:today options:0];
                NSMutableArray *hit = [NSMutableArray array];
                for (NSIndexPath *ip in ips)
                    if ([self.sections[ip.section][ip.row][rDate] compare:cut] == NSOrderedAscending) [hit addObject:ip];
                UIButtonConfiguration *c = [UIButtonConfiguration grayButtonConfiguration];
                c.cornerStyle = UIButtonConfigurationCornerStyleFixed;
                c.background.cornerRadius = 5;
                c.title = [NSString stringWithFormat:@"%ld ngày", (long)days];
                c.subtitle = [NSString stringWithFormat:@"%lu bản", (unsigned long)hit.count];
                c.titleAlignment = UIButtonConfigurationTitleAlignmentCenter;
                c.contentInsets = NSDirectionalEdgeInsetsMake(6, 2, 6, 2);
                c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
                    NSMutableDictionary *m = [a mutableCopy]; m[NSFontAttributeName] = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold]; return m;
                };
                c.subtitleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
                    NSMutableDictionary *m = [a mutableCopy]; m[NSFontAttributeName] = [UIFont systemFontOfSize:11];
                    m[NSForegroundColorAttributeName] = UIColor.secondaryLabelColor; return m;
                };
                UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
                    [wvc dismissViewControllerAnimated:YES completion:^{
                        for (NSIndexPath *ip in [ws.tableView indexPathsForSelectedRows] ?: @[]) [ws.tableView deselectRowAtIndexPath:ip animated:NO];
                        for (NSIndexPath *ip in hit) [ws.tableView selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
                        [ws updateSelectionUI];
                    }];
                }]];
                b.enabled = hit.count > 0;
                [line addArrangedSubview:b];
            }
            [st addArrangedSubview:line];
        }
    }
    UIScrollView *sv = [UIScrollView new];
    st.translatesAutoresizingMaskIntoConstraints = NO;
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    [sv addSubview:st];
    [vc.view addSubview:sv];
    UILayoutGuide *g = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sv.topAnchor constraintEqualToAnchor:g.topAnchor constant:8], [sv.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [sv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [sv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [st.topAnchor constraintEqualToAnchor:sv.contentLayoutGuide.topAnchor constant:12],
        [st.bottomAnchor constraintEqualToAnchor:sv.contentLayoutGuide.bottomAnchor constant:-12],
        [st.leadingAnchor constraintEqualToAnchor:sv.frameLayoutGuide.leadingAnchor constant:14],
        [st.trailingAnchor constraintEqualToAnchor:sv.frameLayoutGuide.trailingAnchor constant:-14]]];
    vc.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent,
                                                UISheetPresentationControllerDetent.largeDetent];
    vc.sheetPresentationController.prefersGrabberVisible = YES;
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)updateSelectionUI {
    if (!self.selAllBtn) return;
    NSUInteger total = 0;
    for (NSArray *sec in self.sections) total += sec.count;
    NSUInteger n = self.tableView.indexPathsForSelectedRows.count;
    BOOL all = total > 0 && n == total;
    double fs = MIN(CRXSFontScale(), 1.25);
    UIButtonConfiguration *cfg = [UIButtonConfiguration grayButtonConfiguration];
    cfg.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    cfg.background.cornerRadius = 6;
    cfg.baseForegroundColor = UIColor.labelColor;
    cfg.title = @"Chọn tất cả";
    cfg.image = [UIImage systemImageNamed:all ? @"checkmark.circle.fill" : @"circle"];
    cfg.imageColorTransformer = ^UIColor *(UIColor *c) { return all ? UIColor.systemRedColor : UIColor.systemGrayColor; };
    cfg.imagePadding = 10;
    cfg.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:19 * fs];
    cfg.contentInsets = NSDirectionalEdgeInsetsMake(0, 10, 0, 10);
    cfg.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
        NSMutableDictionary *m = [a mutableCopy]; m[NSFontAttributeName] = [UIFont systemFontOfSize:15 * fs weight:UIFontWeightSemibold]; return m;
    };
    self.selAllBtn.configuration = cfg;
    self.selAllBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    self.selCountL.text = [NSString stringWithFormat:@"%lu / %lu đã chọn", (unsigned long)n, (unsigned long)total];
    if (self.editing) self.navigationItem.rightBarButtonItem.title = n ? [NSString stringWithFormat:@"Xoá (%lu)", (unsigned long)n] : @"Xoá";
    // dấu chọn cả ngày ở tiêu đề
    for (NSInteger s = 0; s < (NSInteger)self.sections.count; s++) {
        UIButton *hb = (UIButton *)[[self.tableView headerViewForSection:s] viewWithTag:9000];
        if (hb) [self styleSectionCheck:hb section:s];
    }
}

- (BOOL)sectionFullySelected:(NSInteger)s {
    NSArray *sel = self.tableView.indexPathsForSelectedRows;
    NSUInteger n = 0;
    for (NSIndexPath *ip in sel) if (ip.section == s) n++;
    return n > 0 && n == self.sections[s].count;
}

- (void)styleSectionCheck:(UIButton *)b section:(NSInteger)s {
    BOOL on = [self sectionFullySelected:s];
    [b setImage:[UIImage systemImageNamed:on ? @"checkmark.circle.fill" : @"circle"
                        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19]] forState:UIControlStateNormal];
    b.tintColor = on ? UIColor.systemRedColor : UIColor.systemGrayColor;
}

- (void)sectionCheckTapped:(UIButton *)b {
    NSInteger s = b.superview.tag;
    if (s < 0 || s >= (NSInteger)self.sections.count) return;
    NSMutableArray *ips = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.sections[s].count; i++) [ips addObject:[NSIndexPath indexPathForRow:(NSInteger)i inSection:s]];
    [self toggleSelect:ips];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutHeader];
}

- (UIButton *)chip:(NSString *)title key:(NSString *)key icon:(UIImage *)icon {
    UIButtonConfiguration *cfg = [key isEqualToString:self.filterKey]
        ? [UIButtonConfiguration filledButtonConfiguration] : [UIButtonConfiguration grayButtonConfiguration];
    cfg.cornerStyle = UIButtonConfigurationCornerStyleFixed;
    cfg.background.cornerRadius = 5;
    cfg.title = title;
    cfg.image = icon;
    double fs = CRXSFontScale();
    cfg.imagePadding = 5;
    cfg.contentInsets = NSDirectionalEdgeInsetsMake(5 * fs, 10 * fs, 5 * fs, 10 * fs);
    cfg.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:12 * fs weight:UIImageSymbolWeightSemibold];
    cfg.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
        NSMutableDictionary *m = [a mutableCopy];
        m[NSFontAttributeName] = [UIFont systemFontOfSize:13.5 * fs weight:UIFontWeightSemibold];
        return m;
    };
    UIButton *b = [UIButton buttonWithConfiguration:cfg primaryAction:nil];
    b.accessibilityIdentifier = key;
    [b addTarget:self action:@selector(chipTapped:) forControlEvents:UIControlEventTouchUpInside];
    if (![key isEqualToString:@"all"] && ![key isEqualToString:@"star"] && ![key isEqualToString:@"+"] &&
        ![key isEqualToString:@"telephony"] && ![key isEqualToString:@"day"]) {
        [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(chipLongPress:)]];
    }
    return b;
}

static UIImage *CRXSChipIcon(UIImage *img) {
    if (!img) return nil;
    CGFloat d = round(18 * CRXSFontScale());
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(d, d)];
    UIImage *out = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, d, d) cornerRadius:d * 0.23] addClip];
        [img drawInRect:CGRectMake(0, 0, d, d)];
    }];
    return [out imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal]; // giữ màu icon thật
}

- (void)rebuildChips {
    [self.chipFlow.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    NSUInteger stars = 0;
    for (NSDictionary *r in self.all) {
        NSString *k = r[rSource] ?: @"?";
        counts[k] = @(counts[k].integerValue + 1);
        if ([r[rStarred] boolValue]) stars++;
    }
    [self.chipFlow addSubview:[self chip:[NSString stringWithFormat:@"Tất cả %lu", (unsigned long)self.all.count]
                                              key:@"all" icon:CRXSChipIcon(CRXSAppIcon(NSBundle.mainBundle.bundleIdentifier))]];
    for (NSDictionary *src in self.sources) {
        NSString *sid = src[sID];
        UIImage *icon = CRXSChipIcon(CRXSAppIcon(sid)) ?: [UIImage systemImageNamed:@"phone.fill"];
        NSString *t = [NSString stringWithFormat:@"%@%@ %ld", [src[sOn] boolValue] ? @"" : @"⏸ ",
                       src[sName], (long)counts[sid].integerValue];
        [self.chipFlow addSubview:[self chip:t key:sid icon:icon]];
    }
    [self.chipFlow addSubview:[self chip:[NSString stringWithFormat:@"★ %lu", (unsigned long)stars] key:@"star" icon:nil]];
    [self.chipFlow addSubview:[self chip:nil key:@"+" icon:[UIImage systemImageNamed:@"plus"]]];
    [self layoutHeader];
}

- (void)chipTapped:(UIButton *)b {
    NSString *k = b.accessibilityIdentifier;
    if ([k isEqualToString:@"+"]) {
        CRXSAddSourceFlow(self, ^{ [self reload]; });
        return;
    }
    self.filterKey = k;
    [self rebuildChips];
    [self applyFilter];
}

// Giữ lâu mục app: đổi tên, tạm dừng/bật ghi, xoá mục
- (void)chipLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSString *k = g.view.accessibilityIdentifier;
    NSMutableDictionary *p = [CRXSPrefs() mutableCopy];
    NSMutableArray *srcs = [CRXSSources(p) mutableCopy];
    NSMutableDictionary *src = nil;
    for (NSMutableDictionary *d in srcs) if ([d[sID] isEqualToString:k]) src = d;
    if (!src) return;
    void (^commit)(void) = ^{ p[kSources] = srcs; CRXSSavePrefs(p); CRXSWriteFilter(srcs); [self reload]; };

    UIAlertController *sh = [UIAlertController alertControllerWithTitle:src[sName] message:k
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    [sh addAction:[UIAlertAction actionWithTitle:@"Đổi tên" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Tên mục" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = src[sName]; }];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *y) {
            NSString *n = a.textFields.firstObject.text;
            if (n.length) { src[sName] = n; commit(); }
        }]];
        [self presentViewController:a animated:YES completion:nil];
    }]];
    BOOL on = [src[sOn] boolValue];
    [sh addAction:[UIAlertAction actionWithTitle:on ? @"Tạm dừng ghi app này" : @"Bật ghi app này"
                                           style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        src[sOn] = @(!on); commit();
    }]];
    [sh addAction:[UIAlertAction actionWithTitle:@"Xoá mục (giữ bản ghi)" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [srcs removeObject:src]; commit();
    }]];
    [sh addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sh.popoverPresentationController.sourceView = g.view;
    [self presentViewController:sh animated:YES completion:nil];
}

- (void)restoreRightItems {
    UIBarButtonItem *gear = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"gearshape.fill"]
                                                             style:UIBarButtonItemStylePlain target:self action:@selector(openSettings)];
    UIBarButtonItem *calB = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:self.rangeStart ? @"calendar.badge.clock" : @"calendar"]
                                                             style:UIBarButtonItemStylePlain target:self action:@selector(openCalendar)];
    calB.tintColor = self.rangeStart ? UIColor.systemOrangeColor : nil;
    if (!self.editing) self.navigationItem.rightBarButtonItems = @[gear, calB];
}

// Bản ghi của mục đang chọn (chưa lọc ngày) để lịch đếm đúng
- (NSArray *)recordsForCurrentChip {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *r in self.all) {
        if ([self.filterKey isEqualToString:@"star"]) { if (![r[rStarred] boolValue]) continue; }
        else if (![self.filterKey isEqualToString:@"all"] && ![r[rSource] isEqualToString:self.filterKey]) continue;
        [out addObject:r];
    }
    return out;
}

- (void)openCalendar {
    CRXSCalendarViewController *c = [CRXSCalendarViewController new];
    c.records = [self recordsForCurrentChip];
    NSTimeInterval span = self.rangeStart ? [self.rangeEnd timeIntervalSinceDate:self.rangeStart] : 0;
    c.selected = (span > 0 && span <= 90000) ? self.rangeStart : nil;   // chỉ đánh dấu khi đang lọc đúng 1 ngày
    __weak typeof(self) ws = self;
    c.onPick = ^(NSDate *day) {
        if (!day) { [ws applyRangeFrom:nil to:nil kind:0 title:nil]; return; }
        [ws filterUnit:NSCalendarUnitDay containing:day];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:c];
    nav.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent,
                                                 UISheetPresentationControllerDetent.largeDetent];
    nav.sheetPresentationController.prefersGrabberVisible = YES;
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)openSettings {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[CRXSSettingsViewController new]];
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark - Edit / xoá nhiều

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    [super setEditing:editing animated:animated];
    if (editing) {
        UIBarButtonItem *del = [[UIBarButtonItem alloc] initWithTitle:@"Xoá" style:UIBarButtonItemStylePlain
                                                               target:self action:@selector(deleteSelected)];
        del.tintColor = UIColor.systemRedColor;
        self.navigationItem.rightBarButtonItems = @[del];
    } else {
        [self restoreRightItems];
    }
    [self.searchBar resignFirstResponder];
    [self.tableView reloadData];          // hiện/ẩn dấu chọn cả ngày ở tiêu đề
    [self layoutHeader];
    [self updateSelectionUI];
}

- (void)deleteSelected {
    NSMutableArray *rs = [NSMutableArray array];
    for (NSIndexPath *ip in self.tableView.indexPathsForSelectedRows) [rs addObject:self.sections[ip.section][ip.row]];
    if (!rs.count) return;
    unsigned long long bytes = 0;
    for (NSDictionary *r in rs) bytes += [r[rSize] unsignedLongLongValue];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %lu bản ghi?", (unsigned long)rs.count]
        message:[NSString stringWithFormat:@"Giải phóng %@. Không thể hoàn tác.", CRXSFormatSize(bytes)]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [self deleteRecords:rs];
        [self setEditing:NO animated:YES];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)deleteRecords:(NSArray<NSDictionary *> *)rs {
    NSMutableArray *idx = CRXSLoadIndex();
    NSSet *ids = [NSSet setWithArray:[rs valueForKey:rID]];
    for (NSInteger i = (NSInteger)idx.count - 1; i >= 0; i--) {
        if (![ids containsObject:idx[i][rID]]) continue;
        [NSFileManager.defaultManager removeItemAtPath:[CRXS_REC_DIR stringByAppendingPathComponent:idx[i][rFile]] error:nil];
        [idx removeObjectAtIndex:i];
    }
    CRXSSaveIndex(idx);
    [self reload];
}

- (void)updateRecord:(NSDictionary *)r key:(NSString *)k value:(id)v {
    NSMutableArray *idx = CRXSLoadIndex();
    for (NSMutableDictionary *d in idx) if ([d[rID] isEqual:r[rID]]) d[k] = v;
    CRXSSaveIndex(idx);
    [self reload];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return self.sections[s].count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return self.sectionTitles[s]; }

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    UITableViewHeaderFooterView *h = [tv dequeueReusableHeaderFooterViewWithIdentifier:@"sec"] ?:
                                     [[UITableViewHeaderFooterView alloc] initWithReuseIdentifier:@"sec"];
    UIListContentConfiguration *c = [UIListContentConfiguration groupedHeaderConfiguration];
    c.text = self.sectionTitles[s];
    c.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(6, self.editing ? 40 : 16, 4, 16);
    h.contentConfiguration = c;
    UIButton *b = (UIButton *)[h.contentView viewWithTag:9000];
    if (!b) {
        b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.tag = 9000;
        b.frame = CGRectMake(6, 0, 34, 30);
        b.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        [b addTarget:self action:@selector(sectionCheckTapped:) forControlEvents:UIControlEventTouchUpInside];
        [h.contentView addSubview:b];
    }
    h.contentView.tag = s;
    b.hidden = !self.editing;
    b.center = CGPointMake(b.center.x, MAX(15, h.contentView.bounds.size.height / 2));
    [self styleSectionCheck:b section:s];
    return h;
}

- (void)tableView:(UITableView *)tv didDeselectRowAtIndexPath:(NSIndexPath *)ip {
    if (self.editing) [self updateSelectionUI];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSString *rid = [NSString stringWithFormat:@"r%.2f", CRXSFontScale()];
    CRXSRecordCell *c = [tv dequeueReusableCellWithIdentifier:rid] ?:
                        [[CRXSRecordCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid];
    NSDictionary *r = self.sections[ip.section][ip.row];
    [c configure:r sources:self.sources];
    BOOL active = [r[rID] isEqual:self.playingID] && self.player;
    [c setPlaying:active && self.player.playing];
    [c setActive:active current:self.player.currentTime total:self.player.duration];
    c.playB.accessibilityIdentifier = r[rID];
    [c.playB removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
    [c.playB addTarget:self action:@selector(playTapped:) forControlEvents:UIControlEventTouchUpInside];
    return c;
}

#pragma mark - Phát nhanh

- (NSDictionary *)recordWithID:(NSString *)rid {
    for (NSDictionary *r in self.all) if ([r[rID] isEqual:rid]) return r;
    return nil;
}

- (void)refreshPlayIcons {
    for (CRXSRecordCell *c in self.tableView.visibleCells) {
        BOOL active = [c.playB.accessibilityIdentifier isEqual:self.playingID] && self.player;
        [c setPlaying:active && self.player.playing];
        [c setActive:active current:self.player.currentTime total:self.player.duration];
    }
    BOOL needTimer = self.playingID && self.player.playing;
    if (needTimer && !self.progTimer) {
        __weak typeof(self) ws = self;
        self.progTimer = [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *t) { [ws refreshPlayIcons]; }];
    } else if (!needTimer) {
        [self.progTimer invalidate]; self.progTimer = nil;
    }
}

- (void)playTapped:(UIButton *)b {
    NSString *rid = b.accessibilityIdentifier;
    if ([rid isEqual:self.playingID] && self.player) {
        if (self.player.playing) [self.player pause]; else [self.player play];
    } else {
        [self.player stop];
        NSDictionary *r = [self recordWithID:rid];
        NSURL *u = [NSURL fileURLWithPath:[CRXS_REC_DIR stringByAppendingPathComponent:r[rFile] ?: @""]];
        [[AVAudioSession sharedInstance] setCategory:AVAudioSessionCategoryPlayback error:nil];
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
        NSError *err = nil;
        self.player = [[AVAudioPlayer alloc] initWithContentsOfURL:u error:&err];
        self.player.delegate = self;
        self.playingID = rid;
        if (!self.player || ![self.player play]) {
            self.playingID = nil;
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không phát được"
                message:err.localizedDescription ?: @"File ghi âm bị lỗi hoặc đã bị xoá." preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:a animated:YES completion:nil];
        }
    }
    [self refreshPlayIcons];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)p successfully:(BOOL)ok {
    self.playingID = nil;
    self.player = nil;
    [self refreshPlayIcons];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.player stop];
    self.player = nil;
    self.playingID = nil;
    [self refreshPlayIcons];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tv contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)ip point:(CGPoint)pt {
    NSDictionary *r = self.sections[ip.section][ip.row];
    __weak typeof(self) ws = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *sug) {
        NSMutableArray *items = [NSMutableArray array];
        [items addObject:[UIAction actionWithTitle:@"Các cuộc gọi với người này" image:[UIImage systemImageNamed:@"person.crop.circle"]
            identifier:nil handler:^(UIAction *a) { [ws openPersonFor:r]; }]];
        [items addObject:[UIAction actionWithTitle:@"Nghe chi tiết" image:[UIImage systemImageNamed:@"play.circle"]
            identifier:nil handler:^(UIAction *a) {
                CRXSPlayerViewController *p = [CRXSPlayerViewController new]; p.record = r;
                [ws.navigationController pushViewController:p animated:YES];
            }]];
        if (CRXSLooksLikePhone(r[rNumber]) || ![r[rSource] isEqualToString:@"telephony"]) {
            NSString *t = [r[rSource] isEqualToString:@"telephony"] ? @"Gọi lại" : CRXSOpenAppTitle(r);
            [items addObject:[UIAction actionWithTitle:t image:[UIImage systemImageNamed:@"phone.arrow.up.right"]
                identifier:nil handler:^(UIAction *a) { CRXSOpenInApp(ws, r); }]];
        }
        [items addObject:[UIAction actionWithTitle:CRXSLooksLikePhone(r[rNumber]) ? @"Sửa số" : @"Gắn số"
            image:[UIImage systemImageNamed:@"number"] identifier:nil handler:^(UIAction *a) {
                CRXSAssignNumber(ws, r, ^(NSString *n) { [ws reload]; });
            }]];
        [items addObject:[UIAction actionWithTitle:@"Chia sẻ" image:[UIImage systemImageNamed:@"square.and.arrow.up"]
            identifier:nil handler:^(UIAction *a) { CRXSShareRecord(ws, r, [tv cellForRowAtIndexPath:ip] ?: ws.view, nil); }]];
        BOOL st = [r[rStarred] boolValue];
        [items addObject:[UIAction actionWithTitle:st ? @"Bỏ sao" : @"Gắn sao" image:[UIImage systemImageNamed:st ? @"star.slash" : @"star"]
            identifier:nil handler:^(UIAction *a) { [ws updateRecord:r key:rStarred value:@(!st)]; }]];
        UIAction *del = [UIAction actionWithTitle:@"Xoá" image:[UIImage systemImageNamed:@"trash"] identifier:nil
            handler:^(UIAction *a) { [ws deleteRecords:@[r]]; }];
        del.attributes = UIMenuElementAttributesDestructive;
        [items addObject:del];
        return [UIMenu menuWithTitle:@"" children:items];
    }];
}

- (void)openPersonFor:(NSDictionary *)r {
    CRXSPersonViewController *p = [CRXSPersonViewController new];
    p.personKey = CRXSPersonKey(r);
    p.sample = r;
    [self.navigationController pushViewController:p animated:YES];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (self.editing) { [self updateSelectionUI]; return; }
    [tv deselectRowAtIndexPath:ip animated:YES];
    CRXSPlayerViewController *p = [CRXSPlayerViewController new];
    p.record = self.sections[ip.section][ip.row];
    [self.navigationController pushViewController:p animated:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *r = self.sections[ip.section][ip.row];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { [self deleteRecords:@[r]]; done(YES); }];
    BOOL starred = [r[rStarred] boolValue];
    UIContextualAction *star = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:starred ? @"Bỏ sao" : @"Gắn sao"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { [self updateRecord:r key:rStarred value:@(!starred)]; done(YES); }];
    star.backgroundColor = UIColor.systemYellowColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[del, star]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *r = self.sections[ip.section][ip.row];
    UIContextualAction *share = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Chia sẻ"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            dispatch_async(dispatch_get_main_queue(), ^{ CRXSShareRecord(self, r, [tv cellForRowAtIndexPath:ip] ?: self.view, nil); });
        }];
    share.backgroundColor = UIColor.systemBlueColor;
    NSMutableArray *acts = [NSMutableArray arrayWithObject:share];
    if (![r[rSource] isEqualToString:@"telephony"]) {
        UIContextualAction *num = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Gắn số"
            handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
                done(YES);
                dispatch_async(dispatch_get_main_queue(), ^{ CRXSAssignNumber(self, r, ^(NSString *n) { [self reload]; }); });
            }];
        num.backgroundColor = UIColor.systemIndigoColor;
        UIContextualAction *open = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
            title:CRXSSourceNameIn(self.sources, r[rSource])
            handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { done(YES); CRXSOpenInApp(self, r); }];
        open.backgroundColor = UIColor.systemTealColor;
        [acts insertObject:open atIndex:0];
        [acts addObject:num];
    }
    if ([r[rSource] isEqualToString:@"telephony"] && CRXSDigits(r[rNumber]).length) {
        UIContextualAction *call = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Gọi lại"
            handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
                NSURL *tel = [NSURL URLWithString:[@"tel://" stringByAppendingString:CRXSDigits(r[rNumber])]];
                [UIApplication.sharedApplication openURL:tel options:@{} completionHandler:nil];
                done(YES);
            }];
        call.backgroundColor = UIColor.systemGreenColor;
        [acts insertObject:call atIndex:0];
    }
    return [UISwipeActionsConfiguration configurationWithActions:acts];
}

@end

#pragma mark - Trang một người

@interface CRXSPersonViewController ()
@property (nonatomic, strong) NSArray<NSDictionary *> *records;
@property (nonatomic, strong) NSArray *sources;
@end

@implementation CRXSPersonViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 62;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}

- (void)reload {
    self.sources = CRXSSources(CRXSPrefs());
    NSMutableArray *rs = [NSMutableArray array];
    for (NSDictionary *r in CRXSLoadIndex()) if ([CRXSPersonKey(r) isEqualToString:self.personKey]) [rs addObject:r];
    [rs sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[rDate] compare:a[rDate]]; }];
    self.records = rs;
    if (rs.count) self.sample = rs.firstObject;
    [self buildHeader];
    [self.tableView reloadData];
}

- (UIView *)statBox:(NSString *)value label:(NSString *)label {
    UIView *box = [UIView new];
    box.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    box.layer.cornerRadius = 12;
    UILabel *v = [UILabel new];
    v.font = [UIFont monospacedDigitSystemFontOfSize:20 weight:UIFontWeightSemibold];
    v.text = value;
    v.adjustsFontSizeToFitWidth = YES;
    UILabel *l = [UILabel new];
    l.font = [UIFont systemFontOfSize:12];
    l.textColor = UIColor.secondaryLabelColor;
    l.text = label;
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[v, l]];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 2;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [st.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:12],
        [st.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-8],
        [st.topAnchor constraintEqualToAnchor:box.topAnchor constant:10],
        [st.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-10]]];
    return box;
}

- (void)buildHeader {
    NSDictionary *r = self.sample;
    NSString *num = CRXSLooksLikePhone(r[rNumber]) ? r[rNumber] : @"";
    NSString *name = [r[rName] length] && ![r[rName] isEqualToString:r[rNumber] ?: @""] ? r[rName] : (num.length ? num : @"Không rõ số");
    self.title = name;

    NSUInteger nIn = 0, nOut = 0; double total = 0, longest = 0;
    NSMutableSet *apps = [NSMutableSet set];
    for (NSDictionary *x in self.records) {
        if ([x[rOutgoing] boolValue]) nOut++; else nIn++;
        double d = [x[rDuration] doubleValue];
        total += d; longest = MAX(longest, d);
        [apps addObject:CRXSSourceNameIn(self.sources, x[rSource])];
    }
    NSUInteger n = self.records.count;
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"dd/MM/yyyy";

    // Avatar + tên + số
    UIView *av = [UIView new];
    av.backgroundColor = UIColor.systemGray2Color;
    av.layer.cornerRadius = 36;
    UIImageView *pi = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"person"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:32]]];
    pi.tintColor = UIColor.whiteColor;
    pi.translatesAutoresizingMaskIntoConstraints = NO;
    [av addSubview:pi];
    av.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [av.widthAnchor constraintEqualToConstant:72], [av.heightAnchor constraintEqualToConstant:72],
        [pi.centerXAnchor constraintEqualToAnchor:av.centerXAnchor], [pi.centerYAnchor constraintEqualToAnchor:av.centerYAnchor]]];
    UILabel *nameL = [UILabel new];
    nameL.font = [UIFont systemFontOfSize:22 weight:UIFontWeightSemibold];
    nameL.textAlignment = NSTextAlignmentCenter;
    nameL.numberOfLines = 2;
    nameL.text = name;
    UILabel *subL = [UILabel new];
    subL.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
    subL.textColor = UIColor.secondaryLabelColor;
    subL.textAlignment = NSTextAlignmentCenter;
    NSString *appsStr = [[apps allObjects] componentsJoinedByString:@", "];
    subL.text = num.length && ![num isEqualToString:name] ? [NSString stringWithFormat:@"%@ · %@", num, appsStr] : appsStr;

    // Nút hành động
    NSMutableArray *btns = [NSMutableArray array];
    __weak typeof(self) ws = self;
    UIButton *(^mk)(NSString *, NSString *, void (^)(void)) = ^UIButton *(NSString *t, NSString *img, void (^h)(void)) {
        UIButtonConfiguration *c = [UIButtonConfiguration tintedButtonConfiguration];
        c.title = t;
        c.image = [UIImage systemImageNamed:img];
        c.imagePlacement = NSDirectionalRectEdgeTop;
        c.imagePadding = 4;
        c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
            NSMutableDictionary *m = [a mutableCopy]; m[NSFontAttributeName] = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium]; return m;
        };
        return [UIButton buttonWithConfiguration:c primaryAction:[UIAction actionWithHandler:^(UIAction *a) { h(); }]];
    };
    if (num.length)
        [btns addObject:mk(@"Gọi", @"phone.fill", ^{
            [UIApplication.sharedApplication openURL:[NSURL URLWithString:[@"tel://" stringByAppendingString:CRXSDigits(num)]]
                                             options:@{} completionHandler:nil];
        })];
    for (NSDictionary *x in self.records) {
        if ([x[rSource] isEqualToString:@"telephony"]) continue;
        NSDictionary *voip = x;
        [btns addObject:mk(CRXSSourceNameIn(self.sources, voip[rSource]), @"bubble.left.and.bubble.right.fill",
                           ^{ CRXSOpenInApp(ws, voip); })];
        break;
    }
    [btns addObject:mk(num.length ? @"Sửa số" : @"Gắn số", @"number", ^{
        CRXSAssignNumber(ws, ws.sample, ^(NSString *nn) {
            NSMutableDictionary *m = [ws.sample mutableCopy]; m[rNumber] = nn; ws.sample = m;
            if (CRXSLooksLikePhone(nn)) ws.personKey = CRXSPersonKey(m);
            [ws reload];
        });
    })];
    UIStackView *btnRow = [[UIStackView alloc] initWithArrangedSubviews:btns];
    btnRow.distribution = UIStackViewDistributionFillEqually;
    btnRow.spacing = 8;

    // Thống kê
    UIStackView *row1 = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self statBox:[NSString stringWithFormat:@"%lu", (unsigned long)n] label:[NSString stringWithFormat:@"cuộc gọi (↙%lu ↗%lu)", (unsigned long)nIn, (unsigned long)nOut]],
        [self statBox:CRXSFormatDuration(total) label:@"tổng thời gian nói"]]];
    UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self statBox:CRXSFormatDuration(n ? total / n : 0) label:[@"trung bình · dài nhất " stringByAppendingString:CRXSFormatDuration(longest)]],
        [self statBox:n ? [df stringFromDate:self.records.firstObject[rDate]] : @"–"
                label:n ? [@"gần nhất · đầu tiên " stringByAppendingString:[df stringFromDate:self.records.lastObject[rDate]]] : @""]]];
    for (UIStackView *rw in @[row1, row2]) { rw.distribution = UIStackViewDistributionFillEqually; rw.spacing = 8; }

    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[av, nameL, subL]];
    top.axis = UILayoutConstraintAxisVertical;
    top.alignment = UIStackViewAlignmentCenter;
    top.spacing = 4;
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[top, btnRow, row1, row2]];
    all.axis = UILayoutConstraintAxisVertical;
    all.spacing = 10;
    [all setCustomSpacing:14 afterView:top];
    [all setCustomSpacing:14 afterView:btnRow];

    CGFloat W = self.tableView.bounds.size.width ?: UIScreen.mainScreen.bounds.size.width;
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 10)];
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [h addSubview:all];
    [NSLayoutConstraint activateConstraints:@[
        [all.leadingAnchor constraintEqualToAnchor:h.leadingAnchor constant:20],
        [all.trailingAnchor constraintEqualToAnchor:h.trailingAnchor constant:-20],
        [all.topAnchor constraintEqualToAnchor:h.topAnchor constant:8]]];
    [h layoutIfNeeded];
    CGFloat H = [all systemLayoutSizeFittingSize:CGSizeMake(W - 40, UILayoutFittingCompressedSize.height)
                   withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
    h.frame = CGRectMake(0, 0, W, H + 16);
    self.tableView.tableHeaderView = h;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return self.records.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return @"Lịch sử cuộc gọi"; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSString *rid = [NSString stringWithFormat:@"p%.2f", CRXSFontScale()];
    CRXSRecordCell *c = [tv dequeueReusableCellWithIdentifier:rid] ?:
                        [[CRXSRecordCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid];
    NSDictionary *r = self.records[ip.row];
    [c configure:r sources:self.sources];
    // Trong trang người: dòng chính là ngày giờ đầy đủ
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"EEEE, dd/MM/yyyy";
    df.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    c.nameL.text = [df stringFromDate:r[rDate]];
    c.playB.userInteractionEnabled = NO;   // chạm cả dòng để mở màn hình nghe
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    CRXSPlayerViewController *p = [CRXSPlayerViewController new];
    p.record = self.records[ip.row];
    [self.navigationController pushViewController:p animated:YES];
}

@end
