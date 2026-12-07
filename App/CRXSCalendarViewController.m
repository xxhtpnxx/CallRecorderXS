#import "CRXSCalendarViewController.h"
#import "CRXSListViewController.h"
#import "CRXSShared.h"

API_AVAILABLE(ios(16.0))
@interface CRXSCalendarViewController () <UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate>
@end

@interface CRXSCalendarViewController ()
@property (nonatomic, strong) NSMutableDictionary<NSDate *, NSNumber *> *counts;    // ngày -> số bản ghi
@property (nonatomic, strong) NSMutableDictionary<NSDate *, NSNumber *> *seconds;   // ngày -> tổng thời lượng
@property (nonatomic, strong) UILabel *info;
@property (nonatomic, strong) UIDatePicker *legacyPicker;
@end

@implementation CRXSCalendarViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chọn ngày";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Bỏ lọc ngày" style:UIBarButtonItemStylePlain target:self action:@selector(clear)];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];

    NSCalendar *cal = NSCalendar.currentCalendar;
    self.counts = [NSMutableDictionary dictionary];
    self.seconds = [NSMutableDictionary dictionary];
    NSDate *oldest = [NSDate date];
    for (NSDictionary *r in self.records) {
        NSDate *d = [cal startOfDayForDate:r[rDate]];
        self.counts[d] = @(self.counts[d].integerValue + 1);
        self.seconds[d] = @(self.seconds[d].doubleValue + [r[rDuration] doubleValue]);
        if ([r[rDate] compare:oldest] == NSOrderedAscending) oldest = r[rDate];
    }

    UIView *calView;
    if (NSClassFromString(@"UICalendarView")) {   // iOS 16+ (không dùng @available để khỏi cần compiler-rt)
        UICalendarView *cv = [UICalendarView new];
        cv.calendar = cal;
        cv.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
        cv.fontDesign = UIFontDescriptorSystemDesignRounded;
        cv.delegate = self;
        cv.availableDateRange = [[NSDateInterval alloc] initWithStartDate:[cal startOfDayForDate:oldest] endDate:[NSDate date]];
        UICalendarSelectionSingleDate *sel = [[UICalendarSelectionSingleDate alloc] initWithDelegate:self];
        NSDate *show = self.selected ?: [NSDate date];
        sel.selectedDate = self.selected ? [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:show] : nil;
        cv.selectionBehavior = sel;
        cv.visibleDateComponents = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:show];
        calView = cv;
    } else {
        UIDatePicker *dp = [UIDatePicker new];
        dp.datePickerMode = UIDatePickerModeDate;
        dp.preferredDatePickerStyle = UIDatePickerStyleInline;
        dp.minimumDate = oldest;
        dp.maximumDate = [NSDate date];
        dp.date = self.selected ?: [NSDate date];
        [dp addTarget:self action:@selector(legacyChanged:) forControlEvents:UIControlEventValueChanged];
        self.legacyPicker = dp;
        calView = dp;
    }

    // Nút nhanh
    NSArray *quick = @[@[@"Hôm nay", @0], @[@"Hôm qua", @1], @[@"7 ngày trước", @7], @[@"30 ngày trước", @30]];
    UIStackView *q = [UIStackView new];
    q.distribution = UIStackViewDistributionFillEqually;
    q.spacing = 8;
    for (NSArray *it in quick) {
        UIButtonConfiguration *c = [UIButtonConfiguration grayButtonConfiguration];
        c.title = it[0];
        c.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
        c.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
            NSMutableDictionary *m = [a mutableCopy]; m[NSFontAttributeName] = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium]; return m;
        };
        UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
        b.tag = [it[1] integerValue];
        [b addTarget:self action:@selector(quickTapped:) forControlEvents:UIControlEventTouchUpInside];
        [q addArrangedSubview:b];
    }

    self.info = [UILabel new];
    self.info.textAlignment = NSTextAlignmentCenter;
    self.info.textColor = UIColor.secondaryLabelColor;
    self.info.numberOfLines = 0;
    unsigned long total = (unsigned long)self.records.count;
    self.info.text = [NSString stringWithFormat:@"Ngày có số là ngày có bản ghi · %lu bản trong %lu ngày", total, (unsigned long)self.counts.count];

    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[q, calView, self.info]];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 12;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *sv = [UIScrollView new];
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    [sv addSubview:st];
    [self.view addSubview:sv];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sv.topAnchor constraintEqualToAnchor:g.topAnchor], [sv.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [sv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [sv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [st.topAnchor constraintEqualToAnchor:sv.contentLayoutGuide.topAnchor constant:12],
        [st.bottomAnchor constraintEqualToAnchor:sv.contentLayoutGuide.bottomAnchor constant:-12],
        [st.leadingAnchor constraintEqualToAnchor:sv.frameLayoutGuide.leadingAnchor constant:12],
        [st.trailingAnchor constraintEqualToAnchor:sv.frameLayoutGuide.trailingAnchor constant:-12]]];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)finish:(NSDate *)day {
    void (^cb)(NSDate *) = self.onPick;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(day); }];
}

- (void)clear { [self finish:nil]; }

- (void)quickTapped:(UIButton *)b {
    NSDate *d = [NSCalendar.currentCalendar dateByAddingUnit:NSCalendarUnitDay value:-b.tag toDate:[NSDate date] options:0];
    [self finish:[NSCalendar.currentCalendar startOfDayForDate:d]];
}

- (void)legacyChanged:(UIDatePicker *)dp { [self finish:[NSCalendar.currentCalendar startOfDayForDate:dp.date]]; }

#pragma mark - UICalendarView

- (UICalendarViewDecoration *)calendarView:(UICalendarView *)cv decorationForDateComponents:(NSDateComponents *)dc API_AVAILABLE(ios(16.0)) {
    NSDate *d = [NSCalendar.currentCalendar dateFromComponents:dc];
    if (!d) return nil;
    NSInteger n = self.counts[[NSCalendar.currentCalendar startOfDayForDate:d]].integerValue;
    if (n == 0) return nil;
    return [UICalendarViewDecoration decorationWithCustomViewProvider:^UIView *{
        UILabel *l = [UILabel new];
        l.text = n > 99 ? @"99+" : [NSString stringWithFormat:@"%ld", (long)n];
        l.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightBold];
        l.textColor = UIColor.whiteColor;
        l.textAlignment = NSTextAlignmentCenter;
        // Màu đậm dần theo số cuộc gọi trong ngày
        l.backgroundColor = n >= 20 ? UIColor.systemRedColor : n >= 5 ? UIColor.systemOrangeColor : UIColor.systemBlueColor;
        l.layer.cornerRadius = 7;
        l.clipsToBounds = YES;
        [l sizeToFit];
        l.frame = CGRectMake(0, 0, MAX(16, l.bounds.size.width + 8), 14);
        return l;
    }];
}

- (BOOL)dateSelection:(UICalendarSelectionSingleDate *)s canSelectDate:(NSDateComponents *)dc API_AVAILABLE(ios(16.0)) {
    return YES;
}

- (void)dateSelection:(UICalendarSelectionSingleDate *)s didSelectDate:(NSDateComponents *)dc API_AVAILABLE(ios(16.0)) {
    if (!dc) return;
    NSDate *d = [NSCalendar.currentCalendar startOfDayForDate:[NSCalendar.currentCalendar dateFromComponents:dc]];
    NSInteger n = self.counts[d].integerValue;
    self.info.text = n ? [NSString stringWithFormat:@"%ld bản ghi · %@", (long)n, CRXSFormatDuration(self.seconds[d].doubleValue)]
                       : @"Ngày này không có bản ghi";
    if (n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 250 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [self finish:d]; });
    }
}

@end
