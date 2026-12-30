#import "CRXSCalendarViewController.h"
#import "CRXSListViewController.h"
#import "CRXSShared.h"

typedef NS_ENUM(NSInteger, CRXSPickMode) { CRXSPickNone = 0, CRXSPickDays, CRXSPickMonth, CRXSPickYear };

@interface CRXSCalendarViewController ()
@property (nonatomic, strong) NSCalendar *cal;
@property (nonatomic, strong) NSMutableDictionary<NSDate *, NSNumber *> *dayCount;   // đầu ngày -> số cuộc
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *monthCount; // "yyyy-M" -> số cuộc
@property (nonatomic, strong) NSArray<NSNumber *> *years;
@property (nonatomic) NSInteger year, month;            // đang xem
@property (nonatomic, strong) NSDate *a, *b;            // khoảng ngày đang chọn
@property (nonatomic) CRXSPickMode mode;
@property (nonatomic) NSInteger quick;                  // nút nhanh đang sáng (-1 = không)
@property (nonatomic, strong) UISegmentedControl *yearSeg;
@property (nonatomic, strong) UIScrollView *monthScroll;
@property (nonatomic, strong) UIStackView *monthStack, *quickStack, *grid;
@property (nonatomic, strong) UILabel *sumTitle, *sumSub;
@property (nonatomic, strong) UIButton *goBtn;
@end

static UIColor *CRXSAccent(void) { return UIColor.systemBlueColor; }

@implementation CRXSCalendarViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chọn ngày";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.cal = NSCalendar.currentCalendar;
    self.cal.firstWeekday = 2;   // tuần bắt đầu Thứ 2
    self.quick = -1;
    __weak typeof(self) ws = self;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Bỏ lọc" style:UIBarButtonItemStylePlain target:self action:@selector(clear)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
        primaryAction:[UIAction actionWithHandler:^(UIAction *x) { [ws apply]; }]];

    // Đếm số cuộc theo ngày / tháng
    self.dayCount = [NSMutableDictionary dictionary];
    self.monthCount = [NSMutableDictionary dictionary];
    NSMutableSet *ys = [NSMutableSet setWithObject:@([self.cal component:NSCalendarUnitYear fromDate:NSDate.date])];
    for (NSDictionary *r in self.records) {
        NSDate *dt = r[rDate];
        if (![dt isKindOfClass:NSDate.class]) continue;
        NSDate *d = [self.cal startOfDayForDate:dt];
        self.dayCount[d] = @(self.dayCount[d].integerValue + 1);
        NSDateComponents *c = [self.cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:dt];
        NSString *k = [NSString stringWithFormat:@"%ld-%ld", (long)c.year, (long)c.month];
        self.monthCount[k] = @(self.monthCount[k].integerValue + 1);
        [ys addObject:@(c.year)];
    }
    self.years = [ys.allObjects sortedArrayUsingSelector:@selector(compare:)];
    NSDate *focus = self.selected ?: NSDate.date;
    self.year = [self.cal component:NSCalendarUnitYear fromDate:focus];
    self.month = [self.cal component:NSCalendarUnitMonth fromDate:focus];
    if (self.selected) { self.a = [self.cal startOfDayForDate:self.selected]; self.mode = CRXSPickDays; }

    // Bố cục
    UIScrollView *sc = [UIScrollView new];
    sc.translatesAutoresizingMaskIntoConstraints = NO;
    sc.alwaysBounceVertical = YES;
    [self.view addSubview:sc];
    UIStackView *main = [UIStackView new];
    main.axis = UILayoutConstraintAxisVertical;
    main.spacing = 12;
    main.translatesAutoresizingMaskIntoConstraints = NO;
    [sc addSubview:main];

    // Thanh tóm tắt cố định dưới cùng
    UIView *bar = [UIView new];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    bar.backgroundColor = UIColor.secondarySystemBackgroundColor;
    bar.layer.cornerRadius = 16;
    bar.layer.cornerCurve = kCACornerCurveContinuous;
    [self.view addSubview:bar];
    self.sumTitle = [UILabel new];
    self.sumTitle.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    self.sumTitle.adjustsFontSizeToFitWidth = YES;
    self.sumTitle.minimumScaleFactor = 0.7;
    self.sumSub = [UILabel new];
    self.sumSub.font = [UIFont systemFontOfSize:13];
    self.sumSub.textColor = UIColor.secondaryLabelColor;
    UIStackView *txt = [[UIStackView alloc] initWithArrangedSubviews:@[self.sumTitle, self.sumSub]];
    txt.axis = UILayoutConstraintAxisVertical;
    txt.spacing = 2;
    UIButtonConfiguration *gc = [UIButtonConfiguration filledButtonConfiguration];
    gc.cornerStyle = UIButtonConfigurationCornerStyleLarge;
    gc.baseBackgroundColor = CRXSAccent();
    self.goBtn = [UIButton buttonWithConfiguration:gc primaryAction:[UIAction actionWithHandler:^(UIAction *x) { [ws apply]; }]];
    [self.goBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *barS = [[UIStackView alloc] initWithArrangedSubviews:@[txt, self.goBtn]];
    barS.alignment = UIStackViewAlignmentCenter;
    barS.spacing = 10;
    barS.translatesAutoresizingMaskIntoConstraints = NO;
    [bar addSubview:barS];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [sc.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [sc.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [sc.bottomAnchor constraintEqualToAnchor:bar.topAnchor constant:-6],
        [main.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:6],
        [main.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-10],
        [main.leadingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.leadingAnchor constant:14],
        [main.trailingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.trailingAnchor constant:-14],
        [bar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],
        [bar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [bar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],
        [barS.topAnchor constraintEqualToAnchor:bar.topAnchor constant:10],
        [barS.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor constant:-10],
        [barS.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:14],
        [barS.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-10],
        [bar.heightAnchor constraintGreaterThanOrEqualToConstant:60]]];

    // Năm
    NSMutableArray *yt = [NSMutableArray array];
    for (NSNumber *y in self.years) [yt addObject:y.stringValue];
    self.yearSeg = [[UISegmentedControl alloc] initWithItems:yt];
    self.yearSeg.selectedSegmentTintColor = CRXSAccent();
    [self.yearSeg setTitleTextAttributes:@{NSForegroundColorAttributeName: UIColor.whiteColor,
                                           NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]} forState:UIControlStateSelected];
    [self.yearSeg setTitleTextAttributes:@{NSFontAttributeName: [UIFont systemFontOfSize:15]} forState:UIControlStateNormal];
    [self.yearSeg addAction:[UIAction actionWithHandler:^(UIAction *x) {
        ws.year = ws.years[ws.yearSeg.selectedSegmentIndex].integerValue;
        ws.month = [ws lastMonthWithDataIn:ws.year];
        ws.a = ws.b = nil; ws.mode = CRXSPickNone; ws.quick = -1;
        [ws refresh];
    }] forControlEvents:UIControlEventValueChanged];
    [self.yearSeg.heightAnchor constraintEqualToConstant:36].active = YES;
    [main addArrangedSubview:self.yearSeg];

    // Dải tháng
    self.monthScroll = [UIScrollView new];
    self.monthScroll.showsHorizontalScrollIndicator = NO;
    [self.monthScroll.heightAnchor constraintEqualToConstant:74].active = YES;
    self.monthStack = [UIStackView new];
    self.monthStack.spacing = 8;
    self.monthStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.monthScroll addSubview:self.monthStack];
    [NSLayoutConstraint activateConstraints:@[
        [self.monthStack.topAnchor constraintEqualToAnchor:self.monthScroll.contentLayoutGuide.topAnchor],
        [self.monthStack.bottomAnchor constraintEqualToAnchor:self.monthScroll.contentLayoutGuide.bottomAnchor],
        [self.monthStack.leadingAnchor constraintEqualToAnchor:self.monthScroll.contentLayoutGuide.leadingAnchor],
        [self.monthStack.trailingAnchor constraintEqualToAnchor:self.monthScroll.contentLayoutGuide.trailingAnchor],
        [self.monthStack.heightAnchor constraintEqualToAnchor:self.monthScroll.frameLayoutGuide.heightAnchor]]];
    [main addArrangedSubview:self.monthScroll];

    // Nút nhanh
    self.quickStack = [UIStackView new];
    self.quickStack.spacing = 6;
    self.quickStack.distribution = UIStackViewDistributionFillProportionally;
    [main addArrangedSubview:self.quickStack];

    // Thứ
    NSMutableArray *wl = [NSMutableArray array];
    NSArray *wn = @[@"T2", @"T3", @"T4", @"T5", @"T6", @"T7", @"CN"];
    for (NSUInteger i = 0; i < 7; i++) {
        UILabel *l = [UILabel new];
        l.text = wn[i];
        l.textAlignment = NSTextAlignmentCenter;
        l.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        l.textColor = i >= 5 ? UIColor.systemOrangeColor : UIColor.secondaryLabelColor;
        [wl addObject:l];
    }
    UIStackView *wk = [[UIStackView alloc] initWithArrangedSubviews:wl];
    wk.distribution = UIStackViewDistributionFillEqually;
    [main addArrangedSubview:wk];
    [main setCustomSpacing:6 afterView:wk];

    // Lưới ngày
    self.grid = [UIStackView new];
    self.grid.axis = UILayoutConstraintAxisVertical;
    self.grid.spacing = 5;
    [main addArrangedSubview:self.grid];

    [self buildQuick];
    [self refresh];
}

- (NSInteger)lastMonthWithDataIn:(NSInteger)y {
    NSDateComponents *n = [self.cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:NSDate.date];
    NSInteger top = y == n.year ? n.month : 12;
    for (NSInteger m = top; m >= 1; m--) if ([self monthTotal:y m:m] > 0) return m;
    return top;
}

- (NSInteger)monthTotal:(NSInteger)y m:(NSInteger)m {
    return self.monthCount[[NSString stringWithFormat:@"%ld-%ld", (long)y, (long)m]].integerValue;
}

- (NSInteger)yearTotal:(NSInteger)y {
    NSInteger t = 0;
    for (NSInteger m = 1; m <= 12; m++) t += [self monthTotal:y m:m];
    return t;
}

- (UIButton *)plainButton:(void (^)(void))h {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom primaryAction:[UIAction actionWithHandler:^(UIAction *x) {
        [[UISelectionFeedbackGenerator new] selectionChanged];
        h();
    }]];
    b.layer.cornerCurve = kCACornerCurveContinuous;
    return b;
}

#pragma mark Dựng giao diện

- (void)buildQuick {
    for (UIView *v in self.quickStack.arrangedSubviews) [v removeFromSuperview];
    NSArray *titles = @[@"Hôm nay", @"Hôm qua", @"7 ngày", @"Cả tháng", @"Cả năm"];
    __weak typeof(self) ws = self;
    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *b = [self plainButton:^{ [ws quickTapped:i]; }];
        BOOL on = (NSInteger)i == self.quick;
        [b setTitle:titles[i] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:on ? UIFontWeightSemibold : UIFontWeightRegular];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = 0.75;
        [b setTitleColor:on ? UIColor.systemBackgroundColor : UIColor.labelColor forState:UIControlStateNormal];
        b.backgroundColor = on ? UIColor.labelColor : UIColor.clearColor;
        b.layer.borderWidth = on ? 0 : 1;
        b.layer.borderColor = UIColor.tertiaryLabelColor.CGColor;
        b.layer.cornerRadius = 15;
        [b.heightAnchor constraintEqualToConstant:30].active = YES;
        [self.quickStack addArrangedSubview:b];
    }
}

- (void)buildMonths {
    for (UIView *v in self.monthStack.arrangedSubviews) [v removeFromSuperview];
    NSDateComponents *n = [self.cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:NSDate.date];
    __weak typeof(self) ws = self;
    UIView *sel = nil;
    for (NSInteger m = 1; m <= 12; m++) {
        NSInteger t = [self monthTotal:self.year m:m];
        BOOL future = self.year > n.year || (self.year == n.year && m > n.month);
        BOOL on = m == self.month;
        UIButton *b = [self plainButton:^{
            ws.month = m; ws.a = ws.b = nil; ws.mode = CRXSPickNone; ws.quick = -1;
            [ws refresh];
        }];
        b.enabled = !future;
        b.backgroundColor = on ? CRXSAccent() : UIColor.secondarySystemBackgroundColor;
        b.layer.cornerRadius = 14;
        b.alpha = future || (!t && !on) ? 0.4 : 1;
        UILabel *l1 = [UILabel new], *l2 = [UILabel new], *l3 = [UILabel new];
        l1.text = @"Tháng";
        l1.font = [UIFont systemFontOfSize:10];
        l1.textColor = on ? UIColor.whiteColor : UIColor.secondaryLabelColor;
        l2.text = [NSString stringWithFormat:@"%ld", (long)m];
        l2.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
        l2.textColor = on ? UIColor.whiteColor : UIColor.labelColor;
        l3.text = t ? [NSString stringWithFormat:@"%ld", (long)t] : @"–";
        l3.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold];
        l3.textColor = on ? UIColor.whiteColor : UIColor.systemRedColor;
        UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[l1, l2, l3]];
        st.axis = UILayoutConstraintAxisVertical;
        st.alignment = UIStackViewAlignmentCenter;
        st.spacing = 0;
        st.userInteractionEnabled = NO;
        st.translatesAutoresizingMaskIntoConstraints = NO;
        [b addSubview:st];
        [NSLayoutConstraint activateConstraints:@[[st.centerXAnchor constraintEqualToAnchor:b.centerXAnchor],
            [st.centerYAnchor constraintEqualToAnchor:b.centerYAnchor], [b.widthAnchor constraintEqualToConstant:60]]];
        [self.monthStack addArrangedSubview:b];
        if (on) sel = b;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        [ws.monthScroll layoutIfNeeded];
        if (!sel) return;
        CGFloat x = sel.frame.origin.x - (ws.monthScroll.bounds.size.width - sel.frame.size.width) / 2;
        x = MAX(0, MIN(x, ws.monthScroll.contentSize.width - ws.monthScroll.bounds.size.width));
        [ws.monthScroll setContentOffset:CGPointMake(x, 0) animated:NO];
    });
}

- (void)buildGrid {
    for (UIView *v in self.grid.arrangedSubviews) [v removeFromSuperview];
    NSDateComponents *c = [NSDateComponents new];
    c.year = self.year; c.month = self.month; c.day = 1;
    NSDate *first = [self.cal dateFromComponents:c];
    NSInteger days = [self.cal rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:first].length;
    NSInteger off = ([self.cal component:NSCalendarUnitWeekday fromDate:first] + 5) % 7;   // Thứ 2 = 0
    NSDate *today = [self.cal startOfDayForDate:NSDate.date];
    NSDate *lo = nil, *hi = nil;
    if (self.mode == CRXSPickDays && self.a) {
        NSDate *bb = self.b ?: self.a;
        lo = [self.a compare:bb] == NSOrderedAscending ? self.a : bb;
        hi = lo == self.a ? bb : self.a;
    }
    BOOL wholeShown = self.mode == CRXSPickMonth || self.mode == CRXSPickYear;
    __weak typeof(self) ws = self;
    UIStackView *row = nil;
    NSInteger cells = off + days, rows = (cells + 6) / 7;
    for (NSInteger i = 0; i < rows * 7; i++) {
        if (i % 7 == 0) {
            row = [UIStackView new];
            row.distribution = UIStackViewDistributionFillEqually;
            row.spacing = 5;
            [row.heightAnchor constraintEqualToConstant:50].active = YES;
            [self.grid addArrangedSubview:row];
        }
        NSInteger d = i - off + 1;
        if (d < 1 || d > days) { [row addArrangedSubview:[UIView new]]; continue; }
        c.day = d;
        NSDate *day = [self.cal dateFromComponents:c];
        NSInteger n = self.dayCount[day].integerValue;
        BOOL future = [day compare:today] == NSOrderedDescending;
        BOOL sel = lo && ([day isEqualToDate:lo] || [day isEqualToDate:hi]);
        BOOL inR = (lo && [day compare:lo] == NSOrderedDescending && [day compare:hi] == NSOrderedAscending) || (wholeShown && !future);
        UIButton *b = [self plainButton:^{ [ws tapDay:day]; }];
        b.enabled = !future;
        b.layer.cornerRadius = 12;
        b.backgroundColor = sel ? CRXSAccent()
                          : inR ? [CRXSAccent() colorWithAlphaComponent:0.28]
                          : future ? UIColor.clearColor : UIColor.secondarySystemBackgroundColor;
        if ([day isEqualToDate:today] && !sel) { b.layer.borderWidth = 2; b.layer.borderColor = CRXSAccent().CGColor; }
        UILabel *num = [UILabel new];
        num.text = [NSString stringWithFormat:@"%ld", (long)d];
        num.font = [UIFont monospacedDigitSystemFontOfSize:17 weight:UIFontWeightSemibold];
        num.textColor = future ? UIColor.quaternaryLabelColor : sel ? UIColor.whiteColor
                      : (i % 7 >= 5) ? UIColor.systemOrangeColor : UIColor.labelColor;
        UILabel *cnt = [UILabel new];
        cnt.text = future ? @" " : [NSString stringWithFormat:@" %ld ", (long)n];
        cnt.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightBold];
        cnt.textAlignment = NSTextAlignmentCenter;
        cnt.textColor = sel ? CRXSAccent() : n ? UIColor.whiteColor : UIColor.tertiaryLabelColor;
        cnt.backgroundColor = future ? UIColor.clearColor : sel ? UIColor.whiteColor : n ? UIColor.systemRedColor : UIColor.clearColor;
        cnt.layer.cornerRadius = 7;
        cnt.clipsToBounds = YES;
        [cnt.heightAnchor constraintEqualToConstant:14].active = YES;
        [cnt.widthAnchor constraintGreaterThanOrEqualToConstant:18].active = YES;
        UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[num, cnt]];
        st.axis = UILayoutConstraintAxisVertical;
        st.alignment = UIStackViewAlignmentCenter;
        st.spacing = 4;
        st.userInteractionEnabled = NO;
        st.translatesAutoresizingMaskIntoConstraints = NO;
        [b addSubview:st];
        [NSLayoutConstraint activateConstraints:@[[st.centerXAnchor constraintEqualToAnchor:b.centerXAnchor],
                                                  [st.centerYAnchor constraintEqualToAnchor:b.centerYAnchor]]];
        b.accessibilityLabel = [NSString stringWithFormat:@"Ngày %ld tháng %ld, %ld cuộc", (long)d, (long)self.month, (long)n];
        [row addArrangedSubview:b];
    }
}

- (void)refresh {
    NSUInteger yi = [self.years indexOfObject:@(self.year)];
    if (yi != NSNotFound) self.yearSeg.selectedSegmentIndex = yi;
    [self buildMonths];
    [self buildGrid];
    [self buildQuick];
    [self updateSummary];
}

#pragma mark Chọn

- (void)tapDay:(NSDate *)day {
    self.quick = -1;
    if (self.mode != CRXSPickDays || !self.a || self.b) { self.a = day; self.b = nil; }
    else if ([day isEqualToDate:self.a]) self.b = nil;
    else self.b = day;
    self.mode = CRXSPickDays;
    [self refresh];
}

- (void)quickTapped:(NSUInteger)i {
    NSDate *today = [self.cal startOfDayForDate:NSDate.date];
    NSDateComponents *n = [self.cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:today];
    self.quick = i;
    self.a = self.b = nil;
    switch (i) {
        case 0: self.year = n.year; self.month = n.month; self.a = today; self.mode = CRXSPickDays; break;
        case 1: {
            NSDate *y = [self.cal dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:today options:0];
            self.year = [self.cal component:NSCalendarUnitYear fromDate:y]; self.month = [self.cal component:NSCalendarUnitMonth fromDate:y];
            self.a = y; self.mode = CRXSPickDays; break;
        }
        case 2: {
            self.year = n.year; self.month = n.month;
            self.a = [self.cal dateByAddingUnit:NSCalendarUnitDay value:-6 toDate:today options:0]; self.b = today;
            self.mode = CRXSPickDays; break;
        }
        case 3: self.mode = CRXSPickMonth; break;   // tháng đang xem
        default: self.mode = CRXSPickYear; break;   // năm đang xem
    }
    [self refresh];
}

- (void)rangeStart:(NSDate **)s end:(NSDate **)e kind:(NSInteger *)k title:(NSString **)t count:(NSInteger *)cnt {
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM/yyyy"; }
    *s = nil;
    if (self.mode == CRXSPickDays && self.a) {
        NSDate *bb = self.b ?: self.a;
        NSDate *lo = [self.a compare:bb] == NSOrderedAscending ? self.a : bb, *hi = lo == self.a ? bb : self.a;
        *s = lo;
        *e = [self.cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:hi options:0];
        *k = 1;
        *t = [lo isEqualToDate:hi] ? [df stringFromDate:lo]
                                   : [NSString stringWithFormat:@"%@ → %@", [[df stringFromDate:lo] substringToIndex:5], [df stringFromDate:hi]];
        NSInteger n = 0;
        for (NSDate *d = lo; [d compare:hi] != NSOrderedDescending; d = [self.cal dateByAddingUnit:NSCalendarUnitDay value:1 toDate:d options:0])
            n += self.dayCount[d].integerValue;
        *cnt = n;
    } else if (self.mode == CRXSPickMonth) {
        NSDateComponents *c = [NSDateComponents new]; c.year = self.year; c.month = self.month; c.day = 1;
        *s = [self.cal dateFromComponents:c];
        *e = [self.cal dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:*s options:0];
        *k = 2;
        *t = [NSString stringWithFormat:@"Tháng %ld/%ld", (long)self.month, (long)self.year];
        *cnt = [self monthTotal:self.year m:self.month];
    } else if (self.mode == CRXSPickYear) {
        NSDateComponents *c = [NSDateComponents new]; c.year = self.year; c.month = 1; c.day = 1;
        *s = [self.cal dateFromComponents:c];
        *e = [self.cal dateByAddingUnit:NSCalendarUnitYear value:1 toDate:*s options:0];
        *k = 3;
        *t = [NSString stringWithFormat:@"Năm %ld", (long)self.year];
        *cnt = [self yearTotal:self.year];
    }
}

- (void)updateSummary {
    NSDate *s, *e; NSInteger k = 0, n = 0; NSString *t = nil;
    [self rangeStart:&s end:&e kind:&k title:&t count:&n];
    if (!s) {
        self.sumTitle.text = [NSString stringWithFormat:@"Tháng %ld/%ld · %ld cuộc", (long)self.month, (long)self.year,
                              (long)[self monthTotal:self.year m:self.month]];
        self.sumSub.text = @"Chạm 1 ngày, chạm thêm 1 ngày để chọn khoảng";
        self.goBtn.hidden = YES;
        return;
    }
    self.sumTitle.text = t;
    self.sumSub.text = [NSString stringWithFormat:@"%ld cuộc gọi", (long)n];
    self.goBtn.hidden = NO;
    UIButtonConfiguration *cf = self.goBtn.configuration;
    cf.attributedTitle = [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"Xem %ld", (long)n]
        attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]}];
    self.goBtn.configuration = cf;
}

- (void)apply {
    NSDate *s, *e; NSInteger k = 0, n = 0; NSString *t = nil;
    [self rangeStart:&s end:&e kind:&k title:&t count:&n];
    void (^cb)(NSDate *, NSDate *, NSInteger, NSString *) = self.onRange;
    [self dismissViewControllerAnimated:YES completion:nil];
    if (s && cb) cb(s, e, k, t);
}

- (void)clear {
    void (^cb)(NSDate *, NSDate *, NSInteger, NSString *) = self.onRange;
    [self dismissViewControllerAnimated:YES completion:nil];
    if (cb) cb(nil, nil, 0, nil);
}

@end
