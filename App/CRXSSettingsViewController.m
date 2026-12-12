#import "CRXSSettingsViewController.h"
#import "CRXSShared.h"
#import "CRXSAppPickerViewController.h"
#import "CRXSBackup.h"

// t: sw (công tắc) | seg (lựa chọn) | num (số) | txt (danh sách) | act (hành động)
#define SW(k, l, d)        @{@"t": @"sw",  @"k": k, @"l": l, @"d": @(d)}
#define NUM(k, l, d, u)    @{@"t": @"num", @"k": k, @"l": l, @"d": @(d), @"u": u}
#define TXT(k, l, ph)      @{@"t": @"txt", @"k": k, @"l": l, @"p": ph}
#define ACT(a, l, red)     @{@"t": @"act", @"a": a, @"l": l, @"red": @(red)}

@interface CRXSSettingsViewController ()
@property (nonatomic, strong) NSMutableDictionary *prefs;
@property (nonatomic, strong) NSArray<NSDictionary *> *spec;
@end

@implementation CRXSSettingsViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Cài đặt";
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(close)];
    [self buildSpec];
}

- (void)buildSpec {
    self.prefs = [CRXSPrefs() mutableCopy];
    NSMutableArray *srcRows = [NSMutableArray array];
    NSArray *srcs = CRXSSources(self.prefs);
    for (NSUInteger i = 0; i < srcs.count; i++) [srcRows addObject:@{@"t": @"src", @"i": @(i), @"l": srcs[i][sName]}];
    [srcRows addObject:ACT(@"addApp", @"＋ Thêm app…", NO)];

    self.spec = @[
        @{@"h": @"Chung", @"rows": @[
            SW(kEnabled, @"Bật ghi âm cuộc gọi", YES),
            @{@"t": @"seg", @"k": kMode, @"l": @"Ghi", @"o": @[@"Tất cả", @"Số lạ", @"Danh bạ"]}]},
        @{@"h": @"Giao diện", @"f": @"Cỡ chữ áp dụng cho danh sách bản ghi và các mục.", @"rows": @[
            @{@"t": @"seg", @"k": kFontSize, @"l": @"Cỡ chữ", @"d": @1, @"o": @[@"Nhỏ", @"Vừa", @"Lớn", @"Rất lớn"]},
            SW(kRecBadge, @"Hiện chấm REC đỏ khi đang ghi", YES),
            @{@"t": @"seg", @"k": kRecBadgeStyle, @"l": @"Kiểu REC", @"d": @0, @"o": @[@"Đảo", @"Viên REC", @"Chấm đỏ"]},
            @{@"t": @"sl", @"k": kRecOffsetY, @"l": @"Lên / xuống", @"min": @(-50), @"max": @(700), @"d": @0, @"u": @"pt"},
            @{@"t": @"seg", @"k": kRecAlign, @"l": @"Ngang", @"d": @1, @"o": @[@"Trái", @"Giữa", @"Phải"]},
            @{@"t": @"sl", @"k": kRecScale, @"l": @"Cỡ", @"min": @70, @"max": @150, @"d": @100, @"u": @"%"},
            @{@"t": @"sl", @"k": kRecAlpha, @"l": @"Độ đậm", @"min": @30, @"max": @100, @"d": @100, @"u": @"%"},
            ACT(@"previewRec", @"Xem thử vị trí REC (4 giây)", NO)]},
        @{@"h": @"Sao lưu",
          @"f": @"Telegram: mở @BotFather → /newbot → chép token vào đây. Mở bot vừa tạo, bấm Start, rồi bấm \"Tự lấy Chat ID\". Mỗi bản ghi mới sẽ được gửi vào bot kèm tên, số, thời gian.\niCloud Drive: chép vào thư mục GhiAmXS (đang thử nghiệm, tuỳ máy có đồng bộ hay không).\nGoogle Drive cần đăng nhập OAuth nên chưa hỗ trợ.",
          @"rows": @[
            SW(kTGEnabled, @"Gửi vào bot Telegram", NO),
            TXT(kTGToken, @"Bot token", @"123456789:AAH…"),
            TXT(kTGChat, @"Chat ID", @"123456789"),
            ACT(@"findChatID", @"Tự lấy Chat ID", NO),
            ACT(@"testTelegram", @"Gửi thử tin nhắn", NO),
            SW(kICloudEnabled, @"Chép vào iCloud Drive (thử nghiệm)", NO),
            ACT(@"backupNow", @"Sao lưu ngay các bản chưa sao lưu", NO)]},
        @{@"h": @"Nguồn ghi âm",
          @"f": @"Giữ lâu một mục trên màn hình chính để đổi tên. Vuốt trái để xoá app khỏi danh sách (bản ghi cũ vẫn giữ). App mới thêm cần mở lại mới bắt đầu ghi.",
          @"rows": srcRows},
        @{@"h": @"Luật thông minh",
          @"f": @"Danh sách cách nhau bởi dấu phẩy, hỗ trợ * ở cuối (vd 1900*, 0886070679). Có thể nhập tên Zalo. Whitelist luôn được ưu tiên.",
          @"rows": @[
            SW(kSkipShort, @"Bỏ qua số tổng đài ngắn (900, 1080…)", YES),
            TXT(kWhitelist, @"Luôn ghi", @"0912345678, Sếp*"),
            TXT(kBlacklist, @"Không bao giờ ghi", @"1900*, 18001091"),
            NUM(kMinDuration, @"Xoá nếu cuộc gọi ngắn hơn", 3, @"giây")]},
        @{@"h": @"Chất lượng ghi âm",
          @"f": @"Dung lượng mỗi phút (mono): Tiết kiệm ~0.25 MB · Chuẩn ~0.5 MB · Cao ~1 MB · Gốc ~3–5 MB (không nén, ALAC).\nStereo tách: giọng bạn bên tai trái, người kia bên tai phải — dễ nghe khi nói chồng nhau.\nTăng âm Mạnh có thể làm rõ tiếng ồn nền; nếu thấy rè hãy để Nhẹ hoặc Tắt.\nÁp dụng cho các cuộc ghi mới.",
          @"rows": @[
            @{@"t": @"seg", @"k": kQuality, @"l": @"Chất lượng", @"d": @1, @"o": @[@"Tiết kiệm", @"Chuẩn", @"Cao", @"Gốc"]},
            @{@"t": @"seg", @"k": kStereoSplit, @"l": @"Kênh", @"d": @0, @"o": @[@"Mono", @"Stereo tách"]},
            @{@"t": @"seg", @"k": kBoostLevel, @"l": @"Tăng âm", @"d": @1, @"o": @[@"Tắt", @"Nhẹ", @"Mạnh"]},
            SW(kSmoothRemote, @"Làm mượt giọng bên kia (giảm rè)", YES),
            SW(kDenoise, @"Lọc tiếng ù và ồn nền", YES)]},
        @{@"h": @"Âm thanh", @"rows": @[

            SW(kSmartFilter, @"Lọc luồng thông minh (chống vọng)", YES)]},
        @{@"h": @"Lưu trữ", @"f": @"Tự dọn chạy khi có bản ghi mới và mỗi 6 giờ. Giới hạn dung lượng 0 = tắt, xoá từ bản cũ nhất.", @"rows": @[
            @{@"t": @"days", @"k": kAutoDeleteDays, @"l": @"Tự xoá bản ghi cũ hơn"},
            NUM(kMaxStorageMB, @"Giới hạn dung lượng", 0, @"MB"),
            SW(kKeepStarred, @"Không xoá bản gắn sao", YES),
            ACT(@"purgeNow", @"Xoá ngay bản ghi cũ hơn…", YES)]},
        @{@"h": @"Bảo mật", @"rows": @[SW(kAppLock, @"Khoá app bằng Face ID", NO)]},
        @{@"h": @"Nâng cao",
          @"f": @"Hook daemon: 1 = AudioUnit vào/ra, 2 = AudioUnitProcess, 4 = AudioConverter (cộng lại, vd 3 hoặc 7). Đổi xong bấm khởi động lại dịch vụ âm thanh. Bật Debug để xem log & giữ file thô khi dò lỗi ghi cuộc gọi SIM.",
          @"rows": @[
            NUM(kDaemonHooks, @"Hook daemon (bitmask)", 3, @""),
            SW(kDebugKeepRaw, @"Debug: giữ file thô + log", NO),
            ACT(@"showLog", @"Xem log", NO),
            ACT(@"showCrashLog", @"Xem log lỗi app (khi bị văng)", NO),
            ACT(@"restartAudio", @"Khởi động lại dịch vụ âm thanh", NO),
            ACT(@"deleteAll", @"Xoá tất cả bản ghi", YES)]},
    ];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)save { CRXSSavePrefs(self.prefs); }

- (NSDictionary *)rowAt:(NSIndexPath *)ip { return self.spec[ip.section][@"rows"][ip.row]; }

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return self.spec.count; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return [self.spec[s][@"rows"] count]; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return self.spec[s][@"h"]; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s { return self.spec[s][@"f"]; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *row = [self rowAt:ip];
    NSString *t = row[@"t"], *k = row[@"k"];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.textLabel.text = row[@"l"];
    c.textLabel.numberOfLines = 0;
    c.selectionStyle = UITableViewCellSelectionStyleDefault;

    if ([t isEqualToString:@"sw"]) {
        UISwitch *s = [UISwitch new];
        s.on = CRXSPrefBool(self.prefs, k, [row[@"d"] boolValue]);
        s.accessibilityIdentifier = k;
        [s addTarget:self action:@selector(switched:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = s;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([t isEqualToString:@"seg"]) {
        UISegmentedControl *sg = [[UISegmentedControl alloc] initWithItems:row[@"o"]];
        sg.selectedSegmentIndex = CRXSPrefInt(self.prefs, k, [row[@"d"] integerValue]);
        sg.accessibilityIdentifier = k;
        [sg addTarget:self action:@selector(segmented:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sg;
        [sg sizeToFit];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([t isEqualToString:@"num"]) {
        NSInteger v = CRXSPrefInt(self.prefs, k, [row[@"d"] integerValue]);
        c.detailTextLabel.text = v == 0 && [row[@"u"] length] && ![k isEqualToString:kMinDuration]
                                     ? @"Tắt" : [NSString stringWithFormat:@"%ld %@", (long)v, row[@"u"]];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([t isEqualToString:@"txt"]) {
        NSString *v = self.prefs[k];
        c.detailTextLabel.text = v.length ? v : @"Trống";
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([t isEqualToString:@"sl"]) {
        NSInteger v = CRXSPrefInt(self.prefs, k, [row[@"d"] integerValue]);
        UISlider *sl = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 150, 30)];
        sl.minimumValue = [row[@"min"] floatValue];
        sl.maximumValue = [row[@"max"] floatValue];
        sl.value = v;
        sl.accessibilityIdentifier = k;
        [sl addTarget:self action:@selector(slid:) forControlEvents:UIControlEventValueChanged];
        [sl addTarget:self action:@selector(previewRec) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
        c.accessoryView = sl;
        c.detailTextLabel.text = nil;
        c.textLabel.text = [NSString stringWithFormat:@"%@  %ld%@", row[@"l"], (long)v, row[@"u"]];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([t isEqualToString:@"days"]) {
        NSInteger v = CRXSPrefInt(self.prefs, k, 0);
        c.detailTextLabel.text = v > 0 ? [NSString stringWithFormat:@"> %ld ngày", (long)v] : @"Tắt";
        c.detailTextLabel.textColor = v > 0 ? UIColor.systemOrangeColor : UIColor.secondaryLabelColor;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([t isEqualToString:@"src"]) {
        NSDictionary *src = CRXSSources(self.prefs)[[row[@"i"] integerValue]];
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        c.textLabel.text = src[sName];
        c.detailTextLabel.text = [src[sID] isEqualToString:@"telephony"] ? @"Cuộc gọi SIM" : src[sID];
        c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        c.imageView.image = [src[sID] isEqualToString:@"telephony"] ? [UIImage systemImageNamed:@"phone.fill"] : CRXSAppIcon(src[sID]);
        c.imageView.layer.cornerRadius = 7; c.imageView.clipsToBounds = YES;
        UISwitch *sw = [UISwitch new];
        sw.on = [src[sOn] boolValue];
        sw.tag = [row[@"i"] integerValue];
        [sw addTarget:self action:@selector(srcSwitched:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([t isEqualToString:@"act"]) {
        c.textLabel.textColor = [row[@"red"] boolValue] ? UIColor.systemRedColor : UIColor.systemBlueColor;
    }
    return c;
}

- (void)srcSwitched:(UISwitch *)s {
    NSMutableArray *srcs = [CRXSSources(self.prefs) mutableCopy];
    srcs[s.tag][sOn] = @(s.on);
    self.prefs[kSources] = srcs;
    [self save];
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *row = [self rowAt:ip];
    if (![row[@"t"] isEqualToString:@"src"]) return NO;
    return ![CRXSSources(self.prefs)[[row[@"i"] integerValue]][sID] isEqualToString:@"telephony"];
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete) return;
    NSMutableArray *srcs = [CRXSSources(self.prefs) mutableCopy];
    [srcs removeObjectAtIndex:[[self rowAt:ip][@"i"] integerValue]];
    self.prefs[kSources] = srcs;
    [self save];
    CRXSWriteFilter(srcs);
    [self buildSpec];
    [tv reloadData];
}

- (void)addApp {
    CRXSAddSourceFlow(self, ^{ [self buildSpec]; [self.tableView reloadData]; });
}

// Thanh trượt vị trí REC: lưu + xem thử ngay (giới hạn 8 lần/giây)
- (void)slid:(UISlider *)sl {
    NSString *k = sl.accessibilityIdentifier;
    NSInteger v = lroundf(sl.value);
    self.prefs[k] = @(v);
    UITableViewCell *c = (UITableViewCell *)sl.superview;
    while (c && ![c isKindOfClass:UITableViewCell.class]) c = (UITableViewCell *)c.superview;
    NSString *label = [[c.textLabel.text componentsSeparatedByString:@"  "] firstObject];
    NSString *unit = [k isEqualToString:kRecOffsetY] ? @"pt" : @"%";
    c.textLabel.text = [NSString stringWithFormat:@"%@  %ld%@", label ?: @"", (long)v, unit];
    static CFAbsoluteTime last = 0;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - last < 0.12) return;
    last = now;
    [self save];
    [self previewRec];
}

- (void)previewRec {
    [self save];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(CRXS_N_RECPREVIEW), NULL, NULL, YES);
}

- (void)switched:(UISwitch *)s {
    NSString *k = s.accessibilityIdentifier;
    self.prefs[k] = @(s.on);
    // Bật sao lưu: chỉ tự gửi bản ghi từ bây giờ; bản cũ dùng "Sao lưu ngay"
    if (s.on && ([k isEqualToString:kTGEnabled] || [k isEqualToString:kICloudEnabled]) && !self.prefs[kBackupSince])
        self.prefs[kBackupSince] = [NSDate date];
    [self save];
}
- (void)segmented:(UISegmentedControl *)s {
    self.prefs[s.accessibilityIdentifier] = @(s.selectedSegmentIndex);
    [self save];
    NSString *k = s.accessibilityIdentifier;
    if ([k isEqualToString:kRecBadgeStyle] || [k isEqualToString:kRecAlign]) [self previewRec];   // thấy ngay vị trí mới
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *row = [self rowAt:ip];
    NSString *t = row[@"t"], *k = row[@"k"];

    if ([t isEqualToString:@"num"] || [t isEqualToString:@"txt"]) {
        BOOL num = [t isEqualToString:@"num"];
        UIAlertController *a = [UIAlertController alertControllerWithTitle:row[@"l"] message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
            f.keyboardType = num ? UIKeyboardTypeNumberPad : UIKeyboardTypeDefault;
            f.placeholder = row[@"p"];
            f.clearButtonMode = UITextFieldViewModeAlways;
            f.text = num ? [NSString stringWithFormat:@"%ld", (long)CRXSPrefInt(self.prefs, k, [row[@"d"] integerValue])]
                         : self.prefs[k];
        }];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            NSString *v = a.textFields.firstObject.text ?: @"";
            self.prefs[k] = num ? @(MAX(0, v.integerValue)) : v;
            [self save];
            [tv reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
        }]];
        [self presentViewController:a animated:YES completion:nil];
    } else if ([t isEqualToString:@"days"]) {
        [self pickDaysTitle:row[@"l"] current:CRXSPrefInt(self.prefs, k, 0) allowOff:YES done:^(NSInteger d) {
            NSInteger removedPreview = [self countOlderThan:d];
            void (^apply)(void) = ^{
                self.prefs[k] = @(d);
                [self save];
                NSUInteger n = CRXSApplyRetention();
                [tv reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
                if (n) [self alert:@"Đã dọn" msg:[NSString stringWithFormat:@"Đã xoá %lu bản ghi cũ.", (unsigned long)n]];
            };
            if (d > 0 && removedPreview > 0) {
                [self confirm:[NSString stringWithFormat:@"Bật tự xoá > %ld ngày?", (long)d]
                          msg:[NSString stringWithFormat:@"%ld bản ghi hiện có sẽ bị xoá ngay.", (long)removedPreview]
                       action:@"Bật và xoá" run:apply];
            } else apply();
        }];
    } else if ([t isEqualToString:@"act"]) {
        SEL sel = NSSelectorFromString(row[@"a"]);
        if ([self respondsToSelector:sel]) ((void (*)(id, SEL))[self methodForSelector:sel])(self, sel);
    }
}

#pragma mark - Hành động

- (void)alert:(NSString *)title msg:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// Gửi văn bản log dạng file .txt qua bảng chia sẻ của iOS (do SpringBoard mở — không văng)
- (void)shareText:(NSString *)text name:(NSString *)name {
    NSString *dir = @"/var/mobile/Documents/GhiAmXS";
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"yyyyMMdd_HHmm";
    NSString *path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@_%@.txt", name, [df stringFromDate:NSDate.date]]];
    NSString *head = [NSString stringWithFormat:@"Ghi âm XS %@ · iOS %@\n\n",
                      NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"], UIDevice.currentDevice.systemVersion];
    if (![[head stringByAppendingString:text ?: @""] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]) {
        UIPasteboard.generalPasteboard.string = text;
        [self alert:@"Không tạo được file" msg:@"Đã sao chép log vào bộ nhớ tạm, bạn dán vào tin nhắn nhé."];
        return;
    }
    [@{ @"path": path } writeToFile:CRXS_SHARE_REQ atomically:YES];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), CFSTR(CRXS_N_SHARE), NULL, NULL, YES);
}

- (NSArray<UIBarButtonItem *> *)logButtonsFor:(UITextView *)tv name:(NSString *)name clear:(SEL)clearSel {
    __weak typeof(self) ws = self;
    __weak UITextView *wtv = tv;
    UIBarButtonItem *share = [[UIBarButtonItem alloc] initWithPrimaryAction:[UIAction actionWithTitle:@"" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *a) { [ws shareText:wtv.text name:name]; }]];
    UIBarButtonItem *copy = [[UIBarButtonItem alloc] initWithPrimaryAction:[UIAction actionWithTitle:@"" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) {
            UIPasteboard.generalPasteboard.string = wtv.text;
            [ws alert:@"Đã sao chép" msg:nil];
        }]];
    UIBarButtonItem *clear = [[UIBarButtonItem alloc] initWithPrimaryAction:[UIAction actionWithTitle:@"" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *a) {
            ((void (*)(id, SEL))[ws methodForSelector:clearSel])(ws, clearSel);
        }]];
    clear.tintColor = UIColor.systemRedColor;
    return @[share, copy, clear];
}

- (void)clearCrashLog {
    [NSFileManager.defaultManager removeItemAtPath:CRXS_ROOT_DIR @"/app-crash.log" error:nil];
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)showLog {
    NSString *log = [NSString stringWithContentsOfFile:CRXS_LOG_PATH encoding:NSUTF8StringEncoding error:nil];
    if (!log.length) { [self alert:@"Log trống" msg:@"Bật Debug rồi thực hiện một cuộc gọi để có log."]; return; }
    UIViewController *vc = [UIViewController new];
    vc.title = @"Log";
    UITextView *tv = [UITextView new];
    tv.editable = NO;
    tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    tv.text = log.length > 60000 ? [log substringFromIndex:log.length - 60000] : log;
    vc.view = tv;
    vc.navigationItem.rightBarButtonItems = [self logButtonsFor:tv name:@"crxs-log" clear:@selector(clearLog)];
    [self.navigationController pushViewController:vc animated:YES];
    dispatch_async(dispatch_get_main_queue(), ^{
        [tv scrollRangeToVisible:NSMakeRange(tv.text.length - 1, 1)];
    });
}

- (void)showCrashLog {
    NSString *path = CRXS_ROOT_DIR @"/app-crash.log";
    NSString *log = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    UIViewController *vc = [UIViewController new];
    vc.title = @"Log lỗi app";
    UITextView *tv = [UITextView new];
    tv.editable = NO;
    tv.font = [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightRegular];
    tv.text = log.length > 40000 ? [log substringFromIndex:log.length - 40000] : (log ?: @"Chưa có lỗi nào.");
    vc.view = tv;
    vc.navigationItem.rightBarButtonItems = [self logButtonsFor:tv name:@"crxs-crash" clear:@selector(clearCrashLog)];
    [self.navigationController pushViewController:vc animated:YES];
    dispatch_async(dispatch_get_main_queue(), ^{ if (tv.text.length) [tv scrollRangeToVisible:NSMakeRange(tv.text.length - 1, 1)]; });
}

- (void)clearLog {
    [NSFileManager.defaultManager removeItemAtPath:CRXS_LOG_PATH error:nil];
    [self.navigationController popViewControllerAnimated:YES];
}

- (void)restartAudio {
    int rc = CRXSKillall(@[@"mediaserverd", @"audiomxd"]);
    [self alert:rc == 0 ? @"Đã khởi động lại" : @"Không chạy được killall"
            msg:rc == 0 ? @"Dịch vụ âm thanh sẽ tự bật lại sau vài giây." : @"Hãy cài gói psmisc hoặc dùng terminal: killall -9 mediaserverd audiomxd"];
}

#pragma mark - Mốc ngày

// Đếm bản ghi sẽ bị xoá (tôn trọng "giữ bản gắn sao")
- (NSInteger)countOlderThan:(NSInteger)days {
    if (days <= 0) return 0;
    BOOL keepStar = CRXSPrefBool(self.prefs, kKeepStarred, YES);
    NSInteger n = 0;
    for (NSDictionary *r in CRXSLoadIndex()) {
        if (keepStar && [r[rStarred] boolValue]) continue;
        if (-[r[rDate] timeIntervalSinceNow] > days * 86400.0) n++;
    }
    return n;
}

- (void)pickDaysTitle:(NSString *)title current:(NSInteger)cur allowOff:(BOOL)allowOff done:(void (^)(NSInteger))done {
    UIAlertController *sh = [UIAlertController alertControllerWithTitle:title message:nil
                                                         preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSNumber *n in CRXS_DAY_OPTIONS) {
        NSInteger d = n.integerValue;
        if (d == 0 && !allowOff) continue;
        NSString *label = d == 0 ? @"Tắt" : [NSString stringWithFormat:@"> %ld ngày  (%ld bản)", (long)d, (long)[self countOlderThan:d]];
        if (d == cur) label = [@"✓ " stringByAppendingString:label];
        [sh addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) { done(d); }]];
    }
    [sh addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sh.popoverPresentationController.sourceView = self.view;
    [self presentViewController:sh animated:YES completion:nil];
}

- (void)confirm:(NSString *)title msg:(NSString *)msg action:(NSString *)act run:(void (^)(void))run {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:act style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) { run(); }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)purgeNow {
    [self pickDaysTitle:@"Xoá ngay bản ghi cũ hơn" current:-1 allowOff:NO done:^(NSInteger d) {
        NSInteger n = [self countOlderThan:d];
        if (!n) { [self alert:@"Không có gì để xoá" msg:[NSString stringWithFormat:@"Không có bản ghi nào cũ hơn %ld ngày.", (long)d]]; return; }
        [self confirm:[NSString stringWithFormat:@"Xoá %ld bản ghi?", (long)n]
                  msg:[NSString stringWithFormat:@"Các bản ghi cũ hơn %ld ngày sẽ bị xoá vĩnh viễn.", (long)d]
               action:@"Xoá" run:^{
            NSUInteger k = CRXSPurge(d, 0, CRXSPrefBool(self.prefs, kKeepStarred, YES));
            [self alert:@"Đã xoá" msg:[NSString stringWithFormat:@"Đã xoá %lu bản ghi.", (unsigned long)k]];
        }];
    }];
}

#pragma mark - Sao lưu

- (NSString *)tgToken { return [self.prefs[kTGToken] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }

- (void)findChatID {
    if (!self.tgToken.length) { [self alert:@"Thiếu token" msg:@"Nhập Bot token trước."]; return; }
    CRXSTelegramFindChatID(self.tgToken, ^(NSString *chatID, NSString *who, NSString *err) {
        if (!chatID) { [self alert:@"Chưa lấy được Chat ID" msg:err]; return; }
        self.prefs[kTGChat] = chatID;
        [self save];
        [self buildSpec];
        [self.tableView reloadData];
        [self alert:@"Đã lấy Chat ID" msg:[NSString stringWithFormat:@"%@ — %@", chatID, who ?: @""]];
    });
}

- (void)testTelegram {
    if (!self.tgToken.length || ![self.prefs[kTGChat] length]) { [self alert:@"Thiếu thông tin" msg:@"Nhập Bot token và Chat ID."]; return; }
    CRXSTelegramSendText(self.tgToken, self.prefs[kTGChat], @"✅ Ghi âm XS đã kết nối. Các bản ghi sẽ được gửi vào đây.",
                         ^(BOOL ok, NSString *err) {
        [self alert:ok ? @"Gửi thành công" : @"Gửi thất bại" msg:ok ? @"Kiểm tra tin nhắn trong Telegram." : err];
    });
}

- (void)backupNow {
    NSUInteger n = CRXSBackupPendingCount();
    if (!n) { [self alert:@"Không có gì để sao lưu" msg:@"Bật Telegram hoặc iCloud Drive trước, hoặc mọi bản ghi đã được sao lưu."]; return; }
    [self confirm:[NSString stringWithFormat:@"Sao lưu %lu bản ghi?", (unsigned long)n]
              msg:@"Gửi lần lượt, mỗi bản khoảng 1–2 giây. Có thể thoát app, việc gửi vẫn chạy khi app còn mở nền."
           action:@"Sao lưu" run:^{
        CRXSBackupPending(YES, ^(NSUInteger ok, NSUInteger fail, NSString *err) {
            [self alert:fail ? @"Sao lưu chưa xong" : @"Đã sao lưu"
                    msg:[NSString stringWithFormat:@"Thành công %lu, lỗi %lu.%@", (unsigned long)ok, (unsigned long)fail,
                         err ? [@"\n" stringByAppendingString:err] : @""]];
        });
    }];
}

- (void)deleteAll {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá tất cả bản ghi?"
                                                               message:@"Không thể hoàn tác. Bản gắn sao cũng bị xoá."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        NSFileManager *fm = NSFileManager.defaultManager;
        for (NSString *f in [fm contentsOfDirectoryAtPath:CRXS_REC_DIR error:nil])
            [fm removeItemAtPath:[CRXS_REC_DIR stringByAppendingPathComponent:f] error:nil];
        CRXSSaveIndex(@[]);
        [fm removeItemAtPath:CRXS_RAW_DIR error:nil];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
