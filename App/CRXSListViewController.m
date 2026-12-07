#import "CRXSListViewController.h"
#import "CRXSPlayerViewController.h"
#import "CRXSSettingsViewController.h"
#import "CRXSShared.h"
#import "CRXSAppPickerViewController.h"
#import "CRXSCalendarViewController.h"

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

@interface CRXSRecordCell : UITableViewCell
@property (nonatomic, strong) UILabel *avatar, *nameL, *subL, *metaL, *timeL;
@property (nonatomic, strong) UIImageView *srcIcon, *star;
- (void)configure:(NSDictionary *)r sources:(NSArray *)sources;
@end

@implementation CRXSRecordCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if ((self = [super initWithStyle:style reuseIdentifier:rid])) {
        _avatar = [UILabel new];
        _avatar.textAlignment = NSTextAlignmentCenter;
        _avatar.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
        _avatar.textColor = UIColor.whiteColor;
        _avatar.layer.cornerRadius = 24; _avatar.clipsToBounds = YES;
        _nameL = [UILabel new]; _nameL.font = [UIFont systemFontOfSize:18];
        _subL = [UILabel new];  _subL.font = [UIFont systemFontOfSize:15]; _subL.textColor = UIColor.secondaryLabelColor;
        _metaL = [UILabel new]; _metaL.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightRegular];
        _metaL.textColor = UIColor.tertiaryLabelColor; _metaL.textAlignment = NSTextAlignmentRight;
        _timeL = [UILabel new]; _timeL.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightRegular];
        _timeL.textColor = UIColor.systemBlueColor; _timeL.textAlignment = NSTextAlignmentRight;
        _srcIcon = [UIImageView new]; _srcIcon.contentMode = UIViewContentModeScaleAspectFit;
        _star = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"star.fill"]];
        _star.tintColor = UIColor.systemYellowColor;
        for (UIView *v in @[_avatar, _nameL, _subL, _metaL, _timeL, _srcIcon, _star]) {
            v.translatesAutoresizingMaskIntoConstraints = NO;
            [self.contentView addSubview:v];
        }
        [_nameL setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        UILayoutGuide *g = self.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [_avatar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
            [_avatar.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_avatar.widthAnchor constraintEqualToConstant:48], [_avatar.heightAnchor constraintEqualToConstant:48],
            [_nameL.leadingAnchor constraintEqualToAnchor:_avatar.trailingAnchor constant:12],
            [_nameL.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10],
            [_nameL.trailingAnchor constraintLessThanOrEqualToAnchor:_metaL.leadingAnchor constant:-8],
            [_srcIcon.leadingAnchor constraintEqualToAnchor:_nameL.leadingAnchor],
            [_srcIcon.centerYAnchor constraintEqualToAnchor:_subL.centerYAnchor],
            [_srcIcon.widthAnchor constraintEqualToConstant:18], [_srcIcon.heightAnchor constraintEqualToConstant:18],
            [_subL.leadingAnchor constraintEqualToAnchor:_srcIcon.trailingAnchor constant:4],
            [_subL.topAnchor constraintEqualToAnchor:_nameL.bottomAnchor constant:4],
            [_subL.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-10],
            [_subL.trailingAnchor constraintLessThanOrEqualToAnchor:_timeL.leadingAnchor constant:-8],
            [_metaL.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
            [_metaL.firstBaselineAnchor constraintEqualToAnchor:_nameL.firstBaselineAnchor],
            [_timeL.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
            [_timeL.firstBaselineAnchor constraintEqualToAnchor:_subL.firstBaselineAnchor],
            [_star.trailingAnchor constraintEqualToAnchor:_timeL.leadingAnchor constant:-6],
            [_star.centerYAnchor constraintEqualToAnchor:_timeL.centerYAnchor],
            [_star.widthAnchor constraintEqualToConstant:14], [_star.heightAnchor constraintEqualToConstant:14],
        ]];
    }
    return self;
}

- (void)configure:(NSDictionary *)r sources:(NSArray *)sources {
    NSString *name = [r[rName] length] ? r[rName] : r[rNumber];
    self.nameL.text = name;
    NSString *initial = name.length ? [[name substringToIndex:1] uppercaseString] : @"?";
    BOOL isNumber = CRXSDigits(name).length >= 3 && CRXSDigits(name).length >= name.length - 1;
    self.avatar.text = isNumber ? nil : initial;
    self.avatar.backgroundColor = [UIColor colorWithHue:(fabs((double)name.hash) / (double)NSUIntegerMax)
                                             saturation:0.35 brightness:0.6 alpha:1];
    if (isNumber) {
        self.avatar.backgroundColor = UIColor.systemGrayColor;
        self.avatar.text = @"👤";
    }

    NSString *src = r[rSource];
    BOOL tel = [src isEqualToString:@"telephony"];
    UIImage *appIcon = tel ? nil : CRXSAppIcon(src);
    self.srcIcon.image = appIcon ?: [UIImage systemImageNamed:tel ? @"phone.circle.fill" : @"video.bubble.left.fill"];
    self.srcIcon.tintColor = tel ? UIColor.systemGreenColor : UIColor.systemBlueColor;
    self.srcIcon.layer.cornerRadius = 4; self.srcIcon.clipsToBounds = YES;
    NSString *arrow = [r[rOutgoing] boolValue] ? @"→" : @"←";
    NSString *who = [r[rNumber] length] ? r[rNumber] : CRXSSourceNameIn(sources, src);
    NSString *note = [r[rNote] length] ? [@"  ✎ " stringByAppendingString:r[rNote]] : @"";
    self.subL.text = [NSString stringWithFormat:@"%@%@%@", arrow, who, note];

    self.metaL.text = [NSString stringWithFormat:@"%@ - %@", CRXSFormatDuration([r[rDuration] doubleValue]),
                       CRXSFormatSize([r[rSize] unsignedLongLongValue])];
    static NSDateFormatter *tf;
    if (!tf) { tf = [NSDateFormatter new]; tf.dateFormat = @"HH:mm"; }
    self.timeL.text = [tf stringFromDate:r[rDate]];
    self.star.hidden = ![r[rStarred] boolValue];
}

@end

#pragma mark - List

@interface CRXSListViewController () <UISearchResultsUpdating>
@property (nonatomic, strong) NSMutableArray<NSMutableDictionary *> *all;
@property (nonatomic, strong) NSArray<NSString *> *sectionTitles;
@property (nonatomic, strong) NSArray<NSArray<NSMutableDictionary *> *> *sections;
@property (nonatomic, strong) UISearchController *search;
@property (nonatomic, strong) UILabel *headerLabel;
@property (nonatomic, strong) NSArray<NSMutableDictionary *> *sources;
@property (nonatomic, copy)   NSString *filterKey;     // "all", "star" hoặc id nguồn
@property (nonatomic, strong) UIScrollView *chipScroll;
@property (nonatomic, strong) UIStackView *chipStack;
@property (nonatomic, strong) NSDate *dayFilter;        // nil = mọi ngày
@end

static void CRXSUpdatedCB(CFNotificationCenterRef c, void *observer, CFStringRef n, const void *o, CFDictionaryRef u) {
    CRXSListViewController *vc = (__bridge CRXSListViewController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{ [vc performSelector:@selector(reload)]; });
}

@implementation CRXSListViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Ghi âm XS";
    self.tableView.rowHeight = 76;
    self.tableView.allowsMultipleSelectionDuringEditing = YES;
    [self.tableView registerClass:CRXSRecordCell.class forCellReuseIdentifier:@"r"];

    self.navigationItem.leftBarButtonItem = self.editButtonItem;
    [self restoreRightItems];

    self.search = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.search.searchResultsUpdater = self;
    self.search.obscuresBackgroundDuringPresentation = NO;
    self.search.searchBar.placeholder = @"Tìm tên, số, ghi chú";
    self.navigationItem.searchController = self.search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;

    self.filterKey = @"all";
    [self buildHeader];

    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge void *)self,
                                    CRXSUpdatedCB, CFSTR(CRXS_N_UPDATED), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self reload]; }

- (void)reload {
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
    NSString *q = [self.search.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].lowercaseString;
    NSString *fk = self.filterKey;
    unsigned long long total = 0; NSUInteger count = 0;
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
        NSDate *day = [cal startOfDayForDate:r[rDate]];
        if (self.dayFilter && ![day isEqualToDate:self.dayFilter]) continue;
        if (!curDay || ![day isEqualToDate:curDay]) {
            curDay = day;
            NSString *t = [cal isDateInToday:day] ? @"Hôm nay" : [cal isDateInYesterday:day] ? @"Hôm qua" : [df stringFromDate:day];
            [titles addObject:t];
            [secs addObject:[NSMutableArray array]];
        }
        [secs.lastObject addObject:r];
        total += [r[rSize] unsignedLongLongValue]; count++;
    }
    self.headerLabel.text = [NSString stringWithFormat:@"%lu bản ghi - %@", (unsigned long)count, CRXSFormatSize(total)];
    if (self.dayFilter && count == 0) self.headerLabel.text = @"Ngày này không có bản ghi";
    self.sectionTitles = titles;
    self.sections = secs;
    [self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)sc { [self applyFilter]; }

#pragma mark - Thanh mục: Tất cả | Điện thoại | Zalo | Messenger | … | ★ | +

- (void)buildHeader {
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 92)];
    self.chipScroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 6, h.bounds.size.width, 40)];
    self.chipScroll.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.chipScroll.showsHorizontalScrollIndicator = NO;
    self.chipStack = [UIStackView new];
    self.chipStack.spacing = 8;
    self.chipStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.chipScroll addSubview:self.chipStack];
    UILayoutGuide *cg = self.chipScroll.contentLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [self.chipStack.leadingAnchor constraintEqualToAnchor:cg.leadingAnchor constant:16],
        [self.chipStack.trailingAnchor constraintEqualToAnchor:cg.trailingAnchor constant:-16],
        [self.chipStack.topAnchor constraintEqualToAnchor:cg.topAnchor constant:2],
        [self.chipStack.bottomAnchor constraintEqualToAnchor:cg.bottomAnchor constant:-2],
        [self.chipStack.heightAnchor constraintEqualToConstant:34]]];

    self.headerLabel = [[UILabel alloc] initWithFrame:CGRectMake(0, 52, h.bounds.size.width, 36)];
    self.headerLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.headerLabel.textAlignment = NSTextAlignmentCenter;
    self.headerLabel.textColor = UIColor.secondaryLabelColor;
    self.headerLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
    [h addSubview:self.chipScroll];
    [h addSubview:self.headerLabel];
    self.tableView.tableHeaderView = h;
}

- (UIButton *)chip:(NSString *)title key:(NSString *)key icon:(UIImage *)icon {
    UIButtonConfiguration *cfg = [key isEqualToString:self.filterKey]
        ? [UIButtonConfiguration filledButtonConfiguration] : [UIButtonConfiguration grayButtonConfiguration];
    cfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    cfg.title = title;
    cfg.image = icon;
    cfg.imagePadding = 6;
    cfg.contentInsets = NSDirectionalEdgeInsetsMake(6, 12, 6, 12);
    cfg.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *a) {
        NSMutableDictionary *m = [a mutableCopy];
        m[NSFontAttributeName] = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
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
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(20, 20)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 20, 20) cornerRadius:5] addClip];
        [img drawInRect:CGRectMake(0, 0, 20, 20)];
    }];
}

- (void)rebuildChips {
    for (UIView *v in self.chipStack.arrangedSubviews) { [self.chipStack removeArrangedSubview:v]; [v removeFromSuperview]; }
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    NSUInteger stars = 0;
    for (NSDictionary *r in self.all) {
        NSString *k = r[rSource] ?: @"?";
        counts[k] = @(counts[k].integerValue + 1);
        if ([r[rStarred] boolValue]) stars++;
    }
    if (self.dayFilter) {
        NSDateFormatter *df = [NSDateFormatter new];
        df.dateFormat = @"dd/MM/yyyy";
        UIButton *d = [self chip:[df stringFromDate:self.dayFilter] key:@"day" icon:[UIImage systemImageNamed:@"xmark.circle.fill"]];
        UIButtonConfiguration *cfg = d.configuration;
        cfg.baseBackgroundColor = UIColor.systemOrangeColor;
        cfg.baseForegroundColor = UIColor.whiteColor;
        cfg.background.backgroundColor = UIColor.systemOrangeColor;
        d.configuration = cfg;
        [self.chipStack addArrangedSubview:d];
    }
    [self.chipStack addArrangedSubview:[self chip:[NSString stringWithFormat:@"Tất cả %lu", (unsigned long)self.all.count]
                                              key:@"all" icon:nil]];
    for (NSDictionary *src in self.sources) {
        NSString *sid = src[sID];
        UIImage *icon = [sid isEqualToString:@"telephony"]
            ? [UIImage systemImageNamed:@"phone.fill"] : CRXSChipIcon(CRXSAppIcon(sid));
        NSString *t = [NSString stringWithFormat:@"%@%@ %ld", [src[sOn] boolValue] ? @"" : @"⏸ ",
                       src[sName], (long)counts[sid].integerValue];
        [self.chipStack addArrangedSubview:[self chip:t key:sid icon:icon]];
    }
    [self.chipStack addArrangedSubview:[self chip:[NSString stringWithFormat:@"★ %lu", (unsigned long)stars] key:@"star" icon:nil]];
    [self.chipStack addArrangedSubview:[self chip:nil key:@"+" icon:[UIImage systemImageNamed:@"plus"]]];
}

- (void)chipTapped:(UIButton *)b {
    NSString *k = b.accessibilityIdentifier;
    if ([k isEqualToString:@"day"]) {   // bấm chip ngày = bỏ lọc ngày
        self.dayFilter = nil;
        [self restoreRightItems];
        [self rebuildChips];
        [self applyFilter];
        return;
    }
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
    UIBarButtonItem *calB = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:self.dayFilter ? @"calendar.badge.clock" : @"calendar"]
                                                             style:UIBarButtonItemStylePlain target:self action:@selector(openCalendar)];
    calB.tintColor = self.dayFilter ? UIColor.systemOrangeColor : nil;
    self.navigationItem.rightBarButtonItems = @[gear, calB];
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
    c.selected = self.dayFilter;
    __weak typeof(self) ws = self;
    c.onPick = ^(NSDate *day) {
        ws.dayFilter = day;
        [ws restoreRightItems];
        [ws rebuildChips];
        [ws applyFilter];
        if (day && ws.sections.count)
            [ws.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]
                                atScrollPosition:UITableViewScrollPositionTop animated:YES];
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
        self.navigationItem.rightBarButtonItem = del;
    } else {
        [self restoreRightItems];
    }
}

- (void)deleteSelected {
    NSMutableArray *rs = [NSMutableArray array];
    for (NSIndexPath *ip in self.tableView.indexPathsForSelectedRows) [rs addObject:self.sections[ip.section][ip.row]];
    [self deleteRecords:rs];
    [self setEditing:NO animated:YES];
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

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    CRXSRecordCell *c = [tv dequeueReusableCellWithIdentifier:@"r" forIndexPath:ip];
    [c configure:self.sections[ip.section][ip.row] sources:self.sources];
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (self.editing) return;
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
            NSURL *u = [NSURL fileURLWithPath:[CRXS_REC_DIR stringByAppendingPathComponent:r[rFile]]];
            UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[u] applicationActivities:nil];
            av.popoverPresentationController.sourceView = v;
            [self presentViewController:av animated:YES completion:nil];
            done(YES);
        }];
    share.backgroundColor = UIColor.systemBlueColor;
    NSMutableArray *acts = [NSMutableArray arrayWithObject:share];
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
