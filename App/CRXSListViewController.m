#import "CRXSListViewController.h"
#import "CRXSPlayerViewController.h"
#import "CRXSSettingsViewController.h"
#import "CRXSShared.h"
#import <AVFoundation/AVFoundation.h>
#import <Contacts/Contacts.h>
#import <ContactsUI/ContactsUI.h>
#import <UserNotifications/UserNotifications.h>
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

@interface CRXSRecordCell : UITableViewCell <UIGestureRecognizerDelegate>
@property (nonatomic, strong) UIView *avatar;
@property (nonatomic, strong) UIImageView *avatarIcon, *playBadge, *srcIcon, *star;
@property (nonatomic, strong) UILabel *avatarLetter, *nameL, *subL, *metaL, *timeL;
@property (nonatomic, strong) UIButton *playB;   // phủ lên avatar: chạm để nghe nhanh
@property (nonatomic, strong) UIProgressView *prog;
@property (nonatomic, copy) NSString *metaNormal;
@property (nonatomic, copy) void (^onNumberTap)(UIView *v);   // chạm dòng số -> menu số
// Vuốt tự vẽ: mỗi phần tử @{@"t": tiêu đề, @"i": SF symbol, @"c": UIColor, @"h": block}
@property (nonatomic, copy) NSArray<NSDictionary *> *rightActs, *leftActs;
@property (nonatomic, copy) void (^onSwipeOpen)(id cell);
@property (nonatomic) CGFloat swipeX;
- (void)closeSwipe:(BOOL)animated;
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
        _subL.userInteractionEnabled = YES;
        [_subL addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(numberTapped)]];
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(swipePan:)];
        pan.delegate = self;
        [self addGestureRecognizer:pan];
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

- (void)numberTapped { if (self.onNumberTap) self.onNumberTap(self.subL); }

- (void)prepareForReuse {
    [super prepareForReuse];
    self.onNumberTap = nil;
    [self closeSwipe:NO];
}

#pragma mark Vuốt: 3 nút tròn hiện đè lên phần giờ bên phải, tên/số vẫn hiện

static const CGFloat kOvBtn = 38, kOvGap = 8, kOvEdge = 12, kOvFade = 26, kOvDist = 90;

- (UIView *)overlay { return [self.contentView viewWithTag:7701]; }

- (void)buildOverlay:(NSArray<NSDictionary *> *)acts {
    [[self overlay] removeFromSuperview];
    if (!acts.count) return;
    UIView *ov = [UIView new];
    ov.tag = 7701;
    ov.clipsToBounds = NO;
    // nền tối mờ dần sang trái để che giờ/thời lượng
    UIColor *bg = self.backgroundColor ?: UIColor.systemBackgroundColor;
    bg = [bg resolvedColorWithTraitCollection:self.traitCollection];
    CAGradientLayer *gl = [CAGradientLayer layer];
    gl.name = @"fade";
    gl.colors = @[(id)[bg colorWithAlphaComponent:0].CGColor, (id)bg.CGColor, (id)bg.CGColor];
    gl.startPoint = CGPointMake(0, 0.5);
    gl.endPoint = CGPointMake(1, 0.5);
    [ov.layer addSublayer:gl];
    __weak typeof(self) ws = self;
    for (NSDictionary *a in acts) {
        void (^h)(void) = a[@"h"];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom primaryAction:[UIAction actionWithHandler:^(UIAction *x) {
            [[UIImpactFeedbackGenerator.alloc initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
            [ws closeSwipe:YES];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (h) h(); });
        }]];
        b.backgroundColor = a[@"c"];
        b.layer.cornerRadius = kOvBtn / 2;
        [b setImage:[UIImage systemImageNamed:a[@"i"] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]]
           forState:UIControlStateNormal];
        b.tintColor = a[@"fg"] ?: UIColor.whiteColor;
        b.accessibilityLabel = a[@"t"];
        [ov addSubview:b];
    }
    [self.contentView addSubview:ov];
    [self layoutOverlay];
}

- (void)layoutOverlay {
    UIView *ov = [self overlay];
    if (!ov) return;
    CGRect cb = self.contentView.bounds;
    NSUInteger n = 0;
    for (UIView *v in ov.subviews) if ([v isKindOfClass:UIButton.class]) n++;
    CGFloat w = n * kOvBtn + (n - 1) * kOvGap + kOvEdge + kOvFade;
    ov.frame = CGRectMake(cb.size.width - w, 0, w, cb.size.height);
    for (CALayer *l in ov.layer.sublayers) if ([l.name isEqualToString:@"fade"]) {
        l.frame = ov.bounds;
        ((CAGradientLayer *)l).locations = @[@0, @(kOvFade / w), @1];
    }
    CGFloat x = kOvFade;
    for (UIView *v in ov.subviews) {
        if (![v isKindOfClass:UIButton.class]) continue;
        v.bounds = CGRectMake(0, 0, kOvBtn, kOvBtn);
        v.center = CGPointMake(x + kOvBtn / 2, cb.size.height / 2);
        x += kOvBtn + kOvGap;
    }
}

// p: 0 = ẩn, 1 = hiện hẳn
- (void)applySwipeX:(CGFloat)p {
    p = MAX(0, MIN(1.15, p));
    self.swipeX = p;
    UIView *ov = [self overlay];
    CGFloat q = MIN(1, p);
    ov.hidden = p <= 0;
    ov.alpha = q;
    ov.transform = CGAffineTransformMakeTranslation((1 - q) * 30, 0);
    NSUInteger i = 0;
    for (UIView *v in ov.subviews) {
        if (![v isKindOfClass:UIButton.class]) continue;
        CGFloat k = MAX(0, MIN(1, q * 1.3 - i * 0.12));   // nút bật lần lượt
        CGFloat sc = 0.55 + 0.45 * k + (p > 1 ? (p - 1) * 0.6 : 0);
        v.transform = CGAffineTransformMakeScale(sc, sc);
        i++;
    }
    self.metaL.alpha = self.timeL.alpha = 1 - q;
}

- (void)closeSwipe:(BOOL)animated {
    if (self.swipeX == 0) return;
    void (^done)(BOOL) = ^(BOOL f) { if (self.swipeX == 0) [[self overlay] removeFromSuperview]; };
    if (!animated) { [self applySwipeX:0]; done(YES); return; }
    [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{ [self applySwipeX:0]; } completion:done];
}

- (void)openSwipe {
    [UIView animateWithDuration:0.4 delay:0 usingSpringWithDamping:0.62 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionAllowUserInteraction animations:^{ [self applySwipeX:1]; } completion:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.swipeX != 0) [self layoutOverlay];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (![g isKindOfClass:UIPanGestureRecognizer.class] || g.view != self) return YES;
    if ([self ownerTable].isEditing) return NO;
    CGPoint v = [(UIPanGestureRecognizer *)g velocityInView:self];
    if (fabs(v.x) < fabs(v.y) * 1.3) return NO;
    if (self.swipeX != 0) return YES;
    return v.x < 0 ? self.rightActs.count > 0 : self.leftActs.count > 0;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o {
    return g.view == self;   // không để bộ nhận cử chỉ khác (cuộn bảng, tweak hệ thống…) giành mất cú vuốt
}

- (UITableView *)ownerTable {
    UIView *v = self.superview;
    while (v && ![v isKindOfClass:UITableView.class]) v = v.superview;
    return (UITableView *)v;
}

- (void)swipePan:(UIPanGestureRecognizer *)g {
    static CGFloat start;
    static int dir;   // -1: vuốt trái (nút chính), +1: vuốt phải (chia sẻ/sao)
    CGFloat tx = [g translationInView:self].x;
    switch (g.state) {
        case UIGestureRecognizerStateBegan:
            [self ownerTable].scrollEnabled = NO;   // khoá cuộn dọc trong lúc vuốt ngang
            start = self.swipeX;
            if (start == 0) {
                dir = [g velocityInView:self].x < 0 ? -1 : 1;
                [self buildOverlay:dir < 0 ? self.rightActs : self.leftActs];
                if (self.onSwipeOpen) self.onSwipeOpen(self);
            }
            break;
        case UIGestureRecognizerStateChanged: {
            CGFloat p = start == 0 ? (dir < 0 ? -tx : tx) / kOvDist     // đang mở dần
                                   : 1 - (dir < 0 ? tx : -tx) / kOvDist; // đang đóng dần
            [self applySwipeX:MAX(p, 0.0001)];
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled: {
            [self ownerTable].scrollEnabled = YES;
            CGFloat vx = [g velocityInView:self].x * (dir < 0 ? -1 : 1);   // >0 = hướng mở
            BOOL open = (self.swipeX > 0.45 && vx > -300) || vx > 600;
            if (g.state == UIGestureRecognizerStateCancelled) open = start != 0;
            if (open) [self openSwipe]; else [self closeSwipe:YES];
            break;
        }
        default: break;
    }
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

#pragma mark - Menu số điện thoại

NSString *CRXSPhoneOf(NSDictionary *r) {
    if (CRXSLooksLikePhone(r[rNumber])) return r[rNumber];
    return nil;
}

static NSString *CRXSLocal(NSString *num) {     // +84912… / 84912… -> 0912…
    NSString *d = CRXSDigits(num);
    if ([d hasPrefix:@"+"]) d = [d substringFromIndex:1];
    if ([d hasPrefix:@"84"] && d.length >= 11) d = [@"0" stringByAppendingString:[d substringFromIndex:2]];
    return d;
}

static NSString *CRXSPretty(NSString *num) {    // 0912345678 -> 0912 345 678
    NSString *d = CRXSLocal(num);
    if (d.length != 10) return num;
    return [NSString stringWithFormat:@"%@ %@ %@", [d substringToIndex:4], [d substringWithRange:NSMakeRange(4, 3)], [d substringFromIndex:7]];
}

@interface CRXSContactDone : NSObject <CNContactViewControllerDelegate>
@property (nonatomic, weak) UIViewController *host;
@end
@implementation CRXSContactDone
+ (instancetype)shared { static CRXSContactDone *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [self new]; }); return s; }
- (void)contactViewController:(CNContactViewController *)vc didCompleteWithContact:(CNContact *)contact {
    if (vc.presentingViewController) [vc dismissViewControllerAnimated:YES completion:nil];
    else [vc.navigationController popViewControllerAnimated:YES];
    UIViewController *h = self.host;
    if (contact && [h respondsToSelector:@selector(reload)]) ((void (*)(id, SEL))objc_msgSend)(h, @selector(reload));
}
@end

static UIImage *CRXSIcon(NSString *name, UIColor *color) {   // icon màu trong menu (không bị tô trắng)
    UIImage *im = [UIImage systemImageNamed:name];
    return color ? [im imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal] : im;
}

static id CRXSBlk(void (^b)(void)) { return [b copy]; }   // khối lệnh trong NSDictionary phải nằm trên heap

static void CRXSToast(UIViewController *host, NSString *msg) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:msg preferredStyle:UIAlertControllerStyleAlert];
    [host presentViewController:a animated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [a dismissViewControllerAnimated:YES completion:nil];
        });
    }];
}

static void CRXSOpenZalo(NSString *loc) {      // mở thẳng app Zalo (universal link), không có thì mở trình duyệt
    NSURL *u = [NSURL URLWithString:[@"https://zalo.me/" stringByAppendingString:loc]];
    [UIApplication.sharedApplication openURL:u options:@{UIApplicationOpenURLOptionUniversalLinksOnly: @YES} completionHandler:^(BOOL ok) {
        if (!ok) [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
    }];
}

static void CRXSOpenURL(NSString *s) {
    NSURL *u = [NSURL URLWithString:s];
    if (u) [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
}

@interface CRXSInfoViewController : UIViewController
@property (nonatomic, strong) NSDictionary *record;
@property (nonatomic, weak) UIViewController *host;
@end

void CRXSShowNumberActions(UIViewController *host, NSDictionary *r, UIView *sourceView) {
    CRXSInfoViewController *vc = [CRXSInfoViewController new];
    vc.record = r;
    vc.host = host;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        UISheetPresentationController *sp = nav.sheetPresentationController;
        sp.detents = @[UISheetPresentationControllerDetent.largeDetent];
        sp.prefersGrabberVisible = YES;
    }
    [host presentViewController:nav animated:YES completion:nil];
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
@property (nonatomic, weak) CRXSRecordCell *openSwipeCell;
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
@property (nonatomic, strong) UIButton *clearTimeBtn;            // ✕ bỏ lọc thời gian (chỉ hiện khi đang lọc)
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
    self.tableView.alwaysBounceHorizontal = NO;
    self.tableView.directionalLockEnabled = YES;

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
    __weak typeof(self) wsc = self;
    self.clearTimeBtn = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithHandler:^(UIAction *x) {
        [[UIImpactFeedbackGenerator.alloc initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        [wsc applyRangeFrom:nil to:nil kind:0 title:nil];
    }]];
    [self.clearTimeBtn setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:
        [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    self.clearTimeBtn.tintColor = UIColor.systemRedColor;
    self.clearTimeBtn.backgroundColor = [UIColor.systemRedColor colorWithAlphaComponent:0.18];
    self.clearTimeBtn.layer.cornerCurve = kCACornerCurveContinuous;
    self.clearTimeBtn.accessibilityLabel = @"Bỏ lọc ngày";
    self.clearTimeBtn.hidden = YES;
    [self.headerView addSubview:self.clearTimeBtn];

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
    if (edit) self.clearTimeBtn.hidden = YES;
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
        if (self.rangeStart) {
            // Đang lọc: thu hẹp 4 nút, thêm nút ✕ ở cuối hàng
            CGFloat cw = floor((inner - rowH - gap * 4) / 4);
            for (NSUInteger i = 0; i < self.timeBtns.count; i++) self.timeBtns[i].frame = CGRectMake(12 + i * (cw + gap), y, cw, rowH);
            self.clearTimeBtn.frame = CGRectMake(12 + inner - rowH, y, rowH, rowH);
            self.clearTimeBtn.layer.cornerRadius = 8;
            self.clearTimeBtn.hidden = NO;
        } else {
            rowOf(self.timeBtns, y);
            self.clearTimeBtn.hidden = YES;
        }
        y += rowH + 2;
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
    [self layoutHeader];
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
    c.onRange = ^(NSDate *start, NSDate *end, NSInteger kind, NSString *title) {
        [ws applyRangeFrom:start to:end kind:start ? kind : 0 title:title];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:c];
    nav.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.largeDetent];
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
    __weak typeof(self) wsn = self;
    c.onNumberTap = ^(UIView *v) { if (!wsn.editing) CRXSShowNumberActions(wsn, r, v); };
    c.rightActs = [self swipeActsFor:r right:YES cellAt:ip];
    c.leftActs = [self swipeActsFor:r right:NO cellAt:ip];
    c.onSwipeOpen = ^(CRXSRecordCell *cell) {
        if (wsn.openSwipeCell && wsn.openSwipeCell != cell) [wsn.openSwipeCell closeSwipe:YES];
        wsn.openSwipeCell = cell;
    };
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
        // Hàng nút tròn phía trên: Gọi lại · Zalo · Thông tin · Chia sẻ
        NSString *pn = CRXSPhoneOf(r);
        NSMutableArray *top = [NSMutableArray array];
        if (pn) {
            [top addObject:[UIAction actionWithTitle:@"Gọi lại" image:CRXSIcon(@"phone.fill", UIColor.systemGreenColor) identifier:nil handler:^(UIAction *a) {
                CRXSOpenURL([@"tel:" stringByAppendingString:CRXSLocal(pn)]); }]];
            [top addObject:[UIAction actionWithTitle:@"Zalo" image:CRXSIcon(@"bubble.left.and.bubble.right.fill", UIColor.systemBlueColor) identifier:nil handler:^(UIAction *a) {
                CRXSOpenZalo(CRXSLocal(pn)); }]];
        } else if (![r[rSource] isEqualToString:@"telephony"]) {
            [top addObject:[UIAction actionWithTitle:CRXSSourceNameIn(ws.sources, r[rSource]) image:CRXSIcon(@"bubble.left.and.bubble.right.fill", UIColor.systemBlueColor)
                identifier:nil handler:^(UIAction *a) { CRXSOpenInApp(ws, r); }]];
        }
        [top addObject:[UIAction actionWithTitle:@"Thông tin" image:CRXSIcon(@"info.circle.fill", UIColor.systemCyanColor) identifier:nil handler:^(UIAction *a) {
            CRXSShowNumberActions(ws, r, nil); }]];
        [top addObject:[UIAction actionWithTitle:@"Chia sẻ" image:CRXSIcon(@"square.and.arrow.up", UIColor.systemIndigoColor) identifier:nil handler:^(UIAction *a) {
            CRXSShareRecord(ws, r, [tv cellForRowAtIndexPath:ip] ?: ws.view, nil); }]];
        UIMenu *topM = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:top];
        if ([topM respondsToSelector:NSSelectorFromString(@"setPreferredElementSize:")])   // iOS 16: hàng nút ngang
            [topM setValue:@(top.count <= 3 ? 0 : 1) forKey:@"preferredElementSize"];
        [items addObject:topM];
        [items addObject:[UIAction actionWithTitle:@"Các cuộc gọi với người này" image:CRXSIcon(@"person.crop.circle.fill", UIColor.systemOrangeColor)
            identifier:nil handler:^(UIAction *a) { [ws openPersonFor:r]; }]];
        [items addObject:[UIAction actionWithTitle:@"Nghe chi tiết" image:CRXSIcon(@"play.circle.fill", UIColor.systemPurpleColor)
            identifier:nil handler:^(UIAction *a) {
                CRXSPlayerViewController *p = [CRXSPlayerViewController new]; p.record = r;
                [ws.navigationController pushViewController:p animated:YES];
            }]];
        [items addObject:[UIAction actionWithTitle:CRXSLooksLikePhone(r[rNumber]) ? @"Sửa số" : @"Gắn số"
            image:CRXSIcon(@"number", UIColor.systemTealColor) identifier:nil handler:^(UIAction *a) {
                CRXSAssignNumber(ws, r, ^(NSString *n) { [ws reload]; });
            }]];
        BOOL st = [r[rStarred] boolValue];
        [items addObject:[UIAction actionWithTitle:st ? @"Bỏ sao" : @"Gắn sao" image:CRXSIcon(st ? @"star.slash.fill" : @"star.fill", UIColor.systemYellowColor)
            identifier:nil handler:^(UIAction *a) { [ws updateRecord:r key:rStarred value:@(!st)]; }]];
        UIAction *del = [UIAction actionWithTitle:@"Xoá" image:CRXSIcon(@"trash", UIColor.systemRedColor) identifier:nil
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

- (void)scrollViewDidScroll:(UIScrollView *)sv {
    if (sv == self.tableView && sv.contentOffset.x != 0) sv.contentOffset = CGPointMake(0, sv.contentOffset.y);
}

- (void)scrollViewWillBeginDragging:(UIScrollView *)sv {
    [self.openSwipeCell closeSwipe:YES];
}

- (NSArray<NSDictionary *> *)swipeActsFor:(NSDictionary *)r right:(BOOL)right cellAt:(NSIndexPath *)ip {
    __weak typeof(self) ws = self;
    NSString *num = CRXSPhoneOf(r);
    BOOL tel = [r[rSource] isEqualToString:@"telephony"];
    NSMutableArray *a = [NSMutableArray array];
    if (right) {
        if (num || !tel)
            [a addObject:@{@"t": num ? @"Gọi" : CRXSSourceNameIn(self.sources, r[rSource]), @"i": num ? @"phone.fill" : @"bubble.left.and.bubble.right.fill",
                           @"c": UIColor.systemGreenColor, @"h": CRXSBlk(^{
                if (!num) { CRXSOpenInApp(ws, r); return; }
                NSURL *u = [NSURL URLWithString:[@"tel:" stringByAppendingString:CRXSLocal(num)]];
                [UIApplication.sharedApplication openURL:u options:@{} completionHandler:^(BOOL ok) {
                    if (!ok && ws) CRXSToast(ws, @"Không mở được cuộc gọi");
                }];
            })}];
        [a addObject:@{@"t": @"Thông tin", @"i": @"info.circle.fill", @"c": UIColor.systemBlueColor, @"h": CRXSBlk(^{ if (ws) CRXSShowNumberActions(ws, r, nil); })}];
        [a addObject:@{@"t": @"Xoá", @"i": @"trash.fill", @"c": UIColor.systemRedColor, @"h": CRXSBlk(^{
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"Xoá bản ghi này?" message:nil preferredStyle:UIAlertControllerStyleAlert];
            [al addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
            [al addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { [ws deleteRecords:@[r]]; }]];
            [ws presentViewController:al animated:YES completion:nil];
        })}];
    } else {
        [a addObject:@{@"t": @"Chia sẻ", @"i": @"square.and.arrow.up", @"c": UIColor.systemIndigoColor, @"h": CRXSBlk(^{
            UITableViewCell *cell = [ws.tableView cellForRowAtIndexPath:ip];
            CRXSShareRecord(ws, r, cell ?: ws.view, nil);
        })}];
        BOOL st = [r[rStarred] boolValue];
        [a addObject:@{@"t": st ? @"Bỏ sao" : @"Gắn sao", @"i": st ? @"star.slash.fill" : @"star.fill", @"c": UIColor.systemYellowColor,
                       @"fg": [UIColor colorWithRed:0.25 green:0.18 blue:0 alpha:1], @"h": CRXSBlk(^{ [ws updateRecord:r key:rStarred value:@(!st)]; })}];
        if (!tel)
            [a addObject:@{@"t": num ? @"Sửa số" : @"Gắn số", @"i": @"number", @"c": UIColor.systemTealColor, @"h": CRXSBlk(^{
                CRXSAssignNumber(ws, r, ^(NSString *n) { [ws reload]; });
            })}];
    }
    return a;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (self.editing) { [self updateSelectionUI]; return; }
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.openSwipeCell.swipeX != 0) { [self.openSwipeCell closeSwipe:YES]; return; }
    CRXSPlayerViewController *p = [CRXSPlayerViewController new];
    p.record = self.sections[ip.section][ip.row];
    [self.navigationController pushViewController:p animated:YES];
}

// Vuốt mặc định của iOS không hiện trên một số máy -> dùng vuốt tự vẽ trong CRXSRecordCell
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    return [UISwipeActionsConfiguration configurationWithActions:@[]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    return [UISwipeActionsConfiguration configurationWithActions:@[]];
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
    __weak typeof(self) wsn = self;
    c.onNumberTap = ^(UIView *v) { CRXSShowNumberActions(wsn, r, v); };
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    CRXSPlayerViewController *p = [CRXSPlayerViewController new];
    p.record = self.records[ip.row];
    [self.navigationController pushViewController:p animated:YES];
}

@end

#pragma mark - Trang "Thông tin" số (giống Phone Magic)

static NSString *CRXSCarrier(NSString *num) {
    NSString *d = CRXSLocal(num);
    if (d.length < 3) return @"";
    if ([d hasPrefix:@"02"]) return @"Số cố định";
    if ([d hasPrefix:@"1800"] || [d hasPrefix:@"1900"]) return @"Tổng đài";
    NSString *p = [d substringToIndex:3];
    NSDictionary *m = @{
        @"Viettel": @[@"086", @"096", @"097", @"098", @"032", @"033", @"034", @"035", @"036", @"037", @"038", @"039"],
        @"Vinaphone": @[@"088", @"091", @"094", @"081", @"082", @"083", @"084", @"085"],
        @"MobiFone": @[@"089", @"090", @"093", @"070", @"076", @"077", @"078", @"079"],
        @"Vietnamobile": @[@"092", @"052", @"056", @"058"],
        @"Gmobile": @[@"099", @"059"],
        @"iTel": @[@"087"],
        @"Reddi": @[@"055"]};
    for (NSString *k in m) if ([m[k] containsObject:p]) return k;
    return @"";
}

static NSString *CRXSLongDur(double sec) {
    NSInteger s = (NSInteger)llround(sec);
    if (s < 60) return [NSString stringWithFormat:@"%ld giây", (long)s];
    if (s < 3600) return s % 60 ? [NSString stringWithFormat:@"%ld phút %ld", (long)(s / 60), (long)(s % 60)]
                                : [NSString stringWithFormat:@"%ld phút", (long)(s / 60)];
    return [NSString stringWithFormat:@"%ld giờ %ld phút", (long)(s / 3600), (long)(s % 3600 / 60)];
}

#define kPersonNotes @"personNotes"
#define kPersonTags  @"personTags"

@interface CRXSInfoViewController () <AVAudioPlayerDelegate>
@property (nonatomic, copy) NSString *num, *personKey;
@property (nonatomic, strong) NSArray<NSDictionary *> *history;
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, copy) NSString *playingID;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIButton *> *playBtns;
@end

@implementation CRXSInfoViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Thông tin";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    __weak typeof(self) ws = self;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose
        primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [ws dismissViewControllerAnimated:YES completion:nil]; }]];
    UIScrollView *sc = [UIScrollView new];
    sc.translatesAutoresizingMaskIntoConstraints = NO;
    sc.alwaysBounceVertical = YES;
    [self.view addSubview:sc];
    self.stack = [UIStackView new];
    self.stack.axis = UILayoutConstraintAxisVertical;
    self.stack.spacing = 8;
    self.stack.translatesAutoresizingMaskIntoConstraints = NO;
    [sc addSubview:self.stack];
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:self.view.topAnchor], [sc.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [sc.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [sc.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.stack.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:8],
        [self.stack.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-30],
        [self.stack.leadingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.leadingAnchor constant:16],
        [self.stack.trailingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.trailingAnchor constant:-16]]];
    [self rebuild];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.player stop];
    self.player = nil;
}

- (void)loadData {
    self.num = CRXSPhoneOf(self.record);
    self.personKey = CRXSPersonKey(self.record);
    NSMutableArray *h = [NSMutableArray array];
    for (NSDictionary *x in CRXSLoadIndex()) if ([CRXSPersonKey(x) isEqualToString:self.personKey]) [h addObject:x];
    [h sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[rDate] compare:a[rDate]]; }];
    self.history = h;
}

- (void)rebuild {
    [self loadData];
    for (UIView *v in self.stack.arrangedSubviews) { [self.stack removeArrangedSubview:v]; [v removeFromSuperview]; }
    self.playBtns = [NSMutableDictionary dictionary];
    NSDictionary *r = self.record;
    NSString *name = r[rName];
    BOOL nameIsNum = !name.length || (self.num && [CRXSDigits(name) isEqualToString:CRXSDigits(self.num)]) || CRXSLooksLikePhone(name);

    // Avatar tròn có viền sáng
    UIView *av = [UIView new];
    av.translatesAutoresizingMaskIntoConstraints = NO;
    av.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1];
    av.layer.cornerRadius = 46;
    av.layer.borderWidth = 3;
    av.layer.borderColor = [UIColor colorWithRed:0.30 green:0.85 blue:0.95 alpha:1].CGColor;
    av.layer.shadowColor = [UIColor colorWithRed:0.45 green:0.55 blue:1 alpha:1].CGColor;
    av.layer.shadowOpacity = 0.9; av.layer.shadowRadius = 10; av.layer.shadowOffset = CGSizeZero;
    UILabel *ini = [UILabel new];
    ini.translatesAutoresizingMaskIntoConstraints = NO;
    ini.font = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];
    ini.textColor = [UIColor colorWithRed:0.35 green:0.95 blue:0.85 alpha:1];
    if (!nameIsNum) {
        NSArray *ws = [[name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] componentsSeparatedByString:@" "];
        NSString *a1 = [ws.firstObject length] ? [ws.firstObject substringToIndex:1] : @"";
        NSString *a2 = ws.count > 1 && [ws.lastObject length] ? [ws.lastObject substringToIndex:1] : @"";
        ini.text = [[a1 stringByAppendingString:a2] uppercaseString];
    } else ini.text = self.num ? [CRXSLocal(self.num) substringToIndex:MIN((NSUInteger)2, CRXSLocal(self.num).length)] : @"?";
    [av addSubview:ini];
    [NSLayoutConstraint activateConstraints:@[[av.widthAnchor constraintEqualToConstant:92], [av.heightAnchor constraintEqualToConstant:92],
        [ini.centerXAnchor constraintEqualToAnchor:av.centerXAnchor], [ini.centerYAnchor constraintEqualToAnchor:av.centerYAnchor]]];

    UILabel *big = [UILabel new];
    big.font = [UIFont systemFontOfSize:30 weight:UIFontWeightBold];
    big.textAlignment = NSTextAlignmentCenter;
    big.adjustsFontSizeToFitWidth = YES; big.minimumScaleFactor = 0.6;
    big.text = nameIsNum ? (self.num ? CRXSPretty(self.num) : @"Không rõ số") : name;
    UILabel *sub = [UILabel new];
    sub.font = [UIFont systemFontOfSize:16];
    sub.textColor = UIColor.secondaryLabelColor;
    sub.textAlignment = NSTextAlignmentCenter;
    NSMutableArray *subs = [NSMutableArray array];
    if (!nameIsNum && self.num) [subs addObject:CRXSPretty(self.num)];
    if (self.num && CRXSCarrier(self.num).length) [subs addObject:CRXSCarrier(self.num)];
    if (![r[rSource] isEqualToString:@"telephony"]) [subs addObject:CRXSSourceName(r[rSource])];
    sub.text = [subs componentsJoinedByString:@" · "];
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[av, big, sub]];
    head.axis = UILayoutConstraintAxisVertical;
    head.alignment = UIStackViewAlignmentCenter;
    head.spacing = 6;
    [head setCustomSpacing:14 afterView:av];
    [self.stack addArrangedSubview:head];
    [self.stack setCustomSpacing:20 afterView:head];

    // Lưới nút màu
    __weak typeof(self) ws = self;
    NSMutableArray *tiles = [NSMutableArray array];
    UIColor *(^C)(double, double, double) = ^UIColor *(double R, double G, double B) { return [UIColor colorWithRed:R green:G blue:B alpha:1]; };
    NSString *loc = self.num ? CRXSLocal(self.num) : nil;
    if (loc) {
        [tiles addObject:[self tile:@"Gọi" icon:@"phone.fill" text:nil color:C(0.20, 0.78, 0.35) act:^{ CRXSOpenURL([@"tel://" stringByAppendingString:loc]); }]];
        [tiles addObject:[self tile:@"Zalo" icon:nil text:@"Zalo" color:C(0.0, 0.40, 1.0) act:^{
            CRXSOpenZalo(loc); }]];
        [tiles addObject:[self tile:@"Nhắn tin" icon:@"message.fill" text:nil color:C(0.25, 0.75, 0.95) act:^{ CRXSOpenURL([@"sms:" stringByAppendingString:loc]); }]];
        [tiles addObject:[self tile:@"Chép số" icon:@"doc.on.doc.fill" text:nil color:C(1.0, 0.62, 0.15) act:^{
            UIPasteboard.generalPasteboard.string = loc; CRXSToast(ws, [@"Đã chép " stringByAppendingString:loc]); }]];
        [tiles addObject:[self tile:@"Nhắc gọi" icon:@"alarm.fill" text:nil color:C(1.0, 0.50, 0.20) act:^{ [ws remind]; }]];
        [tiles addObject:[self tile:@"Lưu danh bạ" icon:@"person.crop.circle.badge.plus" text:nil color:C(0.20, 0.80, 0.70) act:^{ [ws saveContact]; }]];
        [tiles addObject:[self tile:@"Ghi âm" icon:@"waveform" text:nil color:C(1.0, 0.80, 0.15) act:^{ [ws openPerson]; }]];
        [tiles addObject:[self tile:@"Link Zalo" icon:@"link" text:nil color:C(0.30, 0.55, 1.0) act:^{
            UIPasteboard.generalPasteboard.string = [@"https://zalo.me/" stringByAppendingString:loc];
            CRXSToast(ws, @"Đã chép link Zalo"); }]];
    } else {
        if (![r[rSource] isEqualToString:@"telephony"])
            [tiles addObject:[self tile:CRXSSourceName(r[rSource]) icon:@"bubble.left.and.bubble.right.fill" text:nil color:C(0.0, 0.40, 1.0)
                                    act:^{ CRXSOpenInApp(ws, ws.record); }]];
        [tiles addObject:[self tile:@"Gắn số" icon:@"number" text:nil color:C(1.0, 0.62, 0.15) act:^{ [ws assign]; }]];
        [tiles addObject:[self tile:@"Ghi âm" icon:@"waveform" text:nil color:C(1.0, 0.80, 0.15) act:^{ [ws openPerson]; }]];
    }
    for (NSUInteger i = 0; i < tiles.count; i += 4) {
        NSMutableArray *rowv = [[tiles subarrayWithRange:NSMakeRange(i, MIN((NSUInteger)4, tiles.count - i))] mutableCopy];
        while (rowv.count < 4) [rowv addObject:[UIView new]];
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:rowv];
        row.distribution = UIStackViewDistributionFillEqually;
        row.spacing = 6;
        [self.stack addArrangedSubview:row];
    }
    [self.stack setCustomSpacing:22 afterView:self.stack.arrangedSubviews.lastObject];

    // Lịch sử ghi âm
    double tot = 0; for (NSDictionary *x in self.history) tot += [x[rDuration] doubleValue];
    [self.stack addArrangedSubview:[self header:[NSString stringWithFormat:@"LỊCH SỬ GHI ÂM · %lu CUỘC · %@",
                                                 (unsigned long)self.history.count, [CRXSLongDur(tot) uppercaseString]]]];
    NSMutableArray *hrows = [NSMutableArray array];
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM/yyyy  HH:mm"; }
    for (NSDictionary *x in [self.history subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)30, self.history.count))]) {
        BOOL out = [x[rOutgoing] boolValue];
        UIColor *col = out ? UIColor.systemBlueColor : UIColor.systemGreenColor;
        UIView *dot = [UIView new]; dot.backgroundColor = col; dot.layer.cornerRadius = 5;
        [dot.widthAnchor constraintEqualToConstant:10].active = YES; [dot.heightAnchor constraintEqualToConstant:10].active = YES;
        UILabel *dl = [UILabel new]; dl.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightMedium];
        dl.textColor = col; dl.text = [df stringFromDate:x[rDate]];
        UILabel *rl = [UILabel new]; rl.font = [UIFont systemFontOfSize:14]; rl.textColor = col; rl.textAlignment = NSTextAlignmentRight;
        NSString *app = [x[rSource] isEqualToString:@"telephony"] ? @"" : [CRXSSourceName(x[rSource]) stringByAppendingString:@" · "];
        rl.text = [NSString stringWithFormat:@"%@%@ · %@", app, out ? @"Gọi đi" : @"Gọi đến", CRXSLongDur([x[rDuration] doubleValue])];
        rl.adjustsFontSizeToFitWidth = YES; rl.minimumScaleFactor = 0.7;
        NSDictionary *rx = x;
        UIButton *pb = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [ws togglePlay:rx]; }]];
        [pb setImage:[UIImage systemImageNamed:@"play.circle" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:24]] forState:UIControlStateNormal];
        [pb.widthAnchor constraintEqualToConstant:34].active = YES;
        if (x[rID]) self.playBtns[x[rID]] = pb;
        UIStackView *hr = [[UIStackView alloc] initWithArrangedSubviews:@[dot, dl, rl, pb]];
        hr.alignment = UIStackViewAlignmentCenter;
        hr.spacing = 10;
        [hr setCustomSpacing:4 afterView:rl];
        [dl setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [hrows addObject:hr];
    }
    if (!hrows.count) {
        UILabel *e = [UILabel new]; e.text = @"Chưa có bản ghi"; e.textColor = UIColor.secondaryLabelColor; [hrows addObject:e];
    }
    [self.stack addArrangedSubview:[self card:hrows]];
    [self.stack setCustomSpacing:22 afterView:self.stack.arrangedSubviews.lastObject];

    // Thông tin
    [self.stack addArrangedSubview:[self header:@"THÔNG TIN"]];
    NSMutableArray *irows = [NSMutableArray array];
    NSDictionary *notes = [NSUserDefaults.standardUserDefaults dictionaryForKey:kPersonNotes];
    NSDictionary *tags = [NSUserDefaults.standardUserDefaults dictionaryForKey:kPersonTags];
    if (loc) {
        [irows addObject:[self infoRow:@"Số điện thoại" icon:@"phone.fill" color:C(0.20, 0.78, 0.35) value:CRXSPretty(self.num)
            valueColor:UIColor.systemGreenColor copy:loc tap:nil]];
        NSString *car = CRXSCarrier(self.num);
        if (car.length)
            [irows addObject:[self infoRow:@"Nhà mạng" icon:@"antenna.radiowaves.left.and.right" color:C(0.95, 0.25, 0.25) value:car
                valueColor:UIColor.secondaryLabelColor copy:nil tap:nil]];
    } else {
        [irows addObject:[self infoRow:@"Số điện thoại" icon:@"phone.fill" color:C(0.20, 0.78, 0.35) value:@"Gắn số ›"
            valueColor:UIColor.systemOrangeColor copy:nil tap:^{ [ws assign]; }]];
    }
    NSString *note = notes[self.personKey];
    [irows addObject:[self infoRow:@"Ghi chú" icon:@"note.text" color:C(1.0, 0.80, 0.20) value:note.length ? note : @"Thêm ghi chú ›"
        valueColor:note.length ? UIColor.labelColor : UIColor.systemGreenColor copy:nil tap:^{ [ws editKey:kPersonNotes title:@"Ghi chú"]; }]];
    NSString *tag = tags[self.personKey];
    [irows addObject:[self infoRow:@"Nhãn" icon:@"tag.fill" color:C(1.0, 0.30, 0.45) value:tag.length ? tag : @"Thêm nhãn ›"
        valueColor:tag.length ? UIColor.labelColor : UIColor.secondaryLabelColor copy:nil tap:^{ [ws editKey:kPersonTags title:@"Nhãn (vd: Khách, Đối tác…)"]; }]];
    if (loc)
        [irows addObject:[self infoRow:@"Zalo" icon:@"bubble.left.fill" color:C(0.0, 0.40, 1.0) value:[@"zalo.me/" stringByAppendingString:loc]
            valueColor:UIColor.systemBlueColor copy:[@"https://zalo.me/" stringByAppendingString:loc]
            tap:^{ CRXSOpenZalo(loc); }]];
    [self.stack addArrangedSubview:[self card:irows]];
}

- (UIView *)tile:(NSString *)title icon:(NSString *)icon text:(NSString *)text color:(UIColor *)color act:(void (^)(void))act {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
        [[UIImpactFeedbackGenerator.alloc initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        act();
    }]];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    b.backgroundColor = color;
    b.layer.cornerRadius = 16;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    if (text) {
        [b setTitle:text forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightHeavy];
    } else {
        [b setImage:[UIImage systemImageNamed:icon withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:24 weight:UIImageSymbolWeightSemibold]]
           forState:UIControlStateNormal];
        b.tintColor = UIColor.whiteColor;
    }
    [NSLayoutConstraint activateConstraints:@[[b.widthAnchor constraintEqualToConstant:58], [b.heightAnchor constraintEqualToConstant:58]]];
    UILabel *l = [UILabel new];
    l.text = title;
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    l.textAlignment = NSTextAlignmentCenter;
    l.adjustsFontSizeToFitWidth = YES; l.minimumScaleFactor = 0.7;
    UIStackView *v = [[UIStackView alloc] initWithArrangedSubviews:@[b, l]];
    v.axis = UILayoutConstraintAxisVertical;
    v.alignment = UIStackViewAlignmentCenter;
    v.spacing = 6;
    v.layoutMargins = UIEdgeInsetsMake(4, 0, 8, 0);
    v.layoutMarginsRelativeArrangement = YES;
    return v;
}

- (UILabel *)header:(NSString *)t {
    UILabel *l = [UILabel new];
    l.text = [@"  " stringByAppendingString:t];
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    l.textColor = UIColor.secondaryLabelColor;
    return l;
}

- (UIView *)card:(NSArray<UIView *> *)rows {
    UIStackView *v = [UIStackView new];
    v.axis = UILayoutConstraintAxisVertical;
    for (NSUInteger i = 0; i < rows.count; i++) {
        UIView *wrap = [UIView new];
        UIView *r = rows[i];
        r.translatesAutoresizingMaskIntoConstraints = NO;
        [wrap addSubview:r];
        [NSLayoutConstraint activateConstraints:@[
            [r.topAnchor constraintEqualToAnchor:wrap.topAnchor constant:11], [r.bottomAnchor constraintEqualToAnchor:wrap.bottomAnchor constant:-11],
            [r.leadingAnchor constraintEqualToAnchor:wrap.leadingAnchor constant:14], [r.trailingAnchor constraintEqualToAnchor:wrap.trailingAnchor constant:-12],
            [wrap.heightAnchor constraintGreaterThanOrEqualToConstant:48]]];
        [v addArrangedSubview:wrap];
        if (i + 1 < rows.count) {
            UIView *sep = [UIView new];
            sep.backgroundColor = UIColor.separatorColor;
            [sep.heightAnchor constraintEqualToConstant:0.5].active = YES;
            [v addArrangedSubview:sep];
        }
    }
    v.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    v.layer.cornerRadius = 14;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.clipsToBounds = YES;
    return v;
}

- (UIView *)infoRow:(NSString *)title icon:(NSString *)icon color:(UIColor *)color value:(NSString *)value valueColor:(UIColor *)vc
               copy:(NSString *)copy tap:(void (^)(void))tap {
    UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:icon
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]];
    iv.tintColor = UIColor.whiteColor;
    iv.contentMode = UIViewContentModeCenter;
    iv.backgroundColor = color;
    iv.layer.cornerRadius = 8;
    [iv.widthAnchor constraintEqualToConstant:32].active = YES;
    [iv.heightAnchor constraintEqualToConstant:32].active = YES;
    UILabel *tl = [UILabel new];
    tl.text = title;
    tl.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [tl setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [tl setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UILabel *vl = [UILabel new];
    vl.text = value;
    vl.textColor = vc;
    vl.font = [UIFont systemFontOfSize:16];
    vl.textAlignment = NSTextAlignmentRight;
    vl.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSMutableArray *parts = [NSMutableArray arrayWithObjects:iv, tl, vl, nil];
    __weak typeof(self) ws = self;
    if (copy) {
        UIButton *cb = [UIButton buttonWithType:UIButtonTypeSystem primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
            UIPasteboard.generalPasteboard.string = copy;
            CRXSToast(ws, @"Đã sao chép");
        }]];
        [cb setImage:[UIImage systemImageNamed:@"doc.on.doc"] forState:UIControlStateNormal];
        cb.tintColor = UIColor.whiteColor;
        cb.backgroundColor = [vc isEqual:UIColor.systemBlueColor] ? UIColor.systemBlueColor : UIColor.systemGreenColor;
        cb.layer.cornerRadius = 8;
        [cb.widthAnchor constraintEqualToConstant:32].active = YES;
        [cb.heightAnchor constraintEqualToConstant:32].active = YES;
        [parts addObject:cb];
    }
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:parts];
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 12;
    if (tap) {
        UIButton *over = [UIButton buttonWithType:UIButtonTypeCustom primaryAction:[UIAction actionWithHandler:^(UIAction *a) { tap(); }]];
        over.translatesAutoresizingMaskIntoConstraints = NO;
        [row insertSubview:over atIndex:0];
        [NSLayoutConstraint activateConstraints:@[[over.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
            [over.trailingAnchor constraintEqualToAnchor:vl.trailingAnchor], [over.topAnchor constraintEqualToAnchor:row.topAnchor],
            [over.bottomAnchor constraintEqualToAnchor:row.bottomAnchor]]];
    }
    return row;
}

#pragma mark Hành động

- (void)openPerson {
    UIViewController *h = self.host;
    NSDictionary *r = self.record;
    [self dismissViewControllerAnimated:YES completion:^{
        CRXSPersonViewController *p = [CRXSPersonViewController new];
        p.personKey = CRXSPersonKey(r);
        p.sample = r;
        UINavigationController *nav = h.navigationController ?: (UINavigationController *)([h isKindOfClass:UINavigationController.class] ? h : nil);
        [nav pushViewController:p animated:YES];
    }];
}

- (void)assign {
    __weak typeof(self) ws = self;
    CRXSAssignNumber(self, self.record, ^(NSString *n) {
        NSMutableDictionary *m = [ws.record mutableCopy]; m[rNumber] = n; ws.record = m;
        [ws rebuild];
        UIViewController *h = ws.host;
        if ([h respondsToSelector:@selector(reload)]) ((void (*)(id, SEL))objc_msgSend)(h, @selector(reload));
    });
}

- (void)editKey:(NSString *)key title:(NSString *)title {
    NSDictionary *cur = [NSUserDefaults.standardUserDefaults dictionaryForKey:key];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = cur[self.personKey]; f.clearButtonMode = UITextFieldViewModeAlways; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSMutableDictionary *m = [cur mutableCopy] ?: [NSMutableDictionary dictionary];
        NSString *t = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) m[ws.personKey] = t; else [m removeObjectForKey:ws.personKey];
        [NSUserDefaults.standardUserDefaults setObject:m forKey:key];
        [ws rebuild];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)saveContact {
    NSString *loc = CRXSLocal(self.num);
    NSString *name = self.record[rName];
    BOOL nameIsNum = !name.length || CRXSLooksLikePhone(name);
    UIAlertController *sh = [UIAlertController alertControllerWithTitle:CRXSPretty(self.num) message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    CNMutableContact *(^mk)(void) = ^CNMutableContact *{
        CNMutableContact *c = [CNMutableContact new];
        c.phoneNumbers = @[[CNLabeledValue labeledValueWithLabel:CNLabelPhoneNumberMobile value:[CNPhoneNumber phoneNumberWithStringValue:loc]]];
        return c;
    };
    [sh addAction:[UIAlertAction actionWithTitle:@"Tạo liên hệ mới" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        CNMutableContact *c = mk();
        if (!nameIsNum) c.givenName = name;
        CNContactViewController *vc = [CNContactViewController viewControllerForNewContact:c];
        vc.contactStore = [CNContactStore new];
        CRXSContactDone.shared.host = ws.host;
        vc.delegate = CRXSContactDone.shared;
        [ws presentViewController:[[UINavigationController alloc] initWithRootViewController:vc] animated:YES completion:nil];
    }]];
    [sh addAction:[UIAlertAction actionWithTitle:@"Thêm vào liên hệ có sẵn" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        CNContactViewController *vc = [CNContactViewController viewControllerForUnknownContact:mk()];
        vc.contactStore = [CNContactStore new];
        vc.allowsActions = YES;
        vc.allowsEditing = YES;
        CRXSContactDone.shared.host = ws.host;
        vc.delegate = CRXSContactDone.shared;
        [ws.navigationController pushViewController:vc animated:YES];
    }]];
    [sh addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sh.popoverPresentationController.sourceView = self.view;
    [self presentViewController:sh animated:YES completion:nil];
}

- (void)remind {
    NSString *who = [self.record[rName] length] ? self.record[rName] : CRXSPretty(self.num);
    NSString *loc = CRXSLocal(self.num);
    UIAlertController *sh = [UIAlertController alertControllerWithTitle:[@"Nhắc gọi " stringByAppendingString:who] message:nil
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    void (^at)(NSString *, NSDate *) = ^(NSString *t, NSDate *when) {
        [sh addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            UNUserNotificationCenter *nc = UNUserNotificationCenter.currentNotificationCenter;
            [nc requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                              completionHandler:^(BOOL ok, NSError *e) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!ok) { CRXSToast(ws, @"Chưa cho phép thông báo cho Ghi âm XS"); return; }
                    UNMutableNotificationContent *c = [UNMutableNotificationContent new];
                    c.title = @"Nhắc gọi lại";
                    c.body = [NSString stringWithFormat:@"%@ · %@", who, loc];
                    c.sound = UNNotificationSound.defaultSound;
                    c.userInfo = @{@"tel": loc};
                    NSTimeInterval dt = MAX(5, when.timeIntervalSinceNow);
                    UNTimeIntervalNotificationTrigger *tr = [UNTimeIntervalNotificationTrigger triggerWithTimeInterval:dt repeats:NO];
                    [nc addNotificationRequest:[UNNotificationRequest requestWithIdentifier:[@"crxs.remind." stringByAppendingString:loc]
                                                                                    content:c trigger:tr] withCompletionHandler:nil];
                    static NSDateFormatter *f; if (!f) { f = [NSDateFormatter new]; f.dateFormat = @"HH:mm dd/MM"; }
                    CRXSToast(ws, [@"Sẽ nhắc lúc " stringByAppendingString:[f stringFromDate:when]]);
                });
            }];
        }]];
    };
    at(@"Sau 15 phút", [NSDate dateWithTimeIntervalSinceNow:15 * 60]);
    at(@"Sau 1 giờ", [NSDate dateWithTimeIntervalSinceNow:3600]);
    at(@"Sau 3 giờ", [NSDate dateWithTimeIntervalSinceNow:3 * 3600]);
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDate *tonight = [cal dateBySettingHour:20 minute:0 second:0 ofDate:NSDate.date options:0];
    if (tonight.timeIntervalSinceNow > 600) at(@"Tối nay 20:00", tonight);
    NSDate *tmr = [cal dateBySettingHour:8 minute:0 second:0 ofDate:[cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:NSDate.date options:0] options:0];
    at(@"Sáng mai 8:00", tmr);
    [sh addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sh.popoverPresentationController.sourceView = self.view;
    [self presentViewController:sh animated:YES completion:nil];
}

- (void)togglePlay:(NSDictionary *)x {
    if (self.player && [self.playingID isEqual:x[rID]]) {
        if (self.player.playing) [self.player pause]; else [self.player play];
        [self updatePlayIcons];
        return;
    }
    [self.player stop];
    NSURL *u = [NSURL fileURLWithPath:[CRXS_REC_DIR stringByAppendingPathComponent:x[rFile] ?: @""]];
    [AVAudioSession.sharedInstance setCategory:AVAudioSessionCategoryPlayback error:nil];
    [AVAudioSession.sharedInstance setActive:YES error:nil];
    NSError *err;
    self.player = [[AVAudioPlayer alloc] initWithContentsOfURL:u error:&err];
    self.player.delegate = self;
    self.playingID = x[rID];
    if (!self.player || ![self.player play]) { self.player = nil; self.playingID = nil; CRXSToast(self, @"Không phát được bản ghi này"); }
    [self updatePlayIcons];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)p successfully:(BOOL)ok {
    self.player = nil; self.playingID = nil;
    [self updatePlayIcons];
}

- (void)updatePlayIcons {
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:24];
    [self.playBtns enumerateKeysAndObjectsUsingBlock:^(NSString *k, UIButton *b, BOOL *stop) {
        BOOL on = [k isEqual:self.playingID] && self.player.playing;
        [b setImage:[UIImage systemImageNamed:on ? @"pause.circle.fill" : @"play.circle" withConfiguration:cfg] forState:UIControlStateNormal];
        b.tintColor = on ? UIColor.systemOrangeColor : UIColor.systemBlueColor;
    }];
}

@end
