#import "CRXSAppPickerViewController.h"
#import "CRXSShared.h"
#import <objc/message.h>

static id CRXSKV(id o, NSString *k);

// Icon "Điện thoại": nền xanh lá + ống nghe trắng (không phụ thuộc file hệ thống)
static UIImage *CRXSDrawPhoneIcon(void) {
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(60, 60)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor colorWithRed:0.20 green:0.80 blue:0.35 alpha:1] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 60, 60) cornerRadius:14] fill];
        UIImage *ph = [[UIImage systemImageNamed:@"phone.fill" withConfiguration:
                        [UIImageSymbolConfiguration configurationWithPointSize:30 weight:UIImageSymbolWeightSemibold]]
                       imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        [ph drawInRect:CGRectMake((60 - ph.size.width) / 2, (60 - ph.size.height) / 2, ph.size.width, ph.size.height)];
    }];
}

// Đọc file icon PNG trong thư mục .app (AppIcon60x60@3x.png …)
static UIImage *CRXSIconFromBundlePath(NSString *bundlePath) {
    if (!bundlePath) return nil;
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[bundlePath stringByAppendingPathComponent:@"Info.plist"]];
    NSMutableArray *names = [NSMutableArray array];
    NSDictionary *prim = info[@"CFBundleIcons"][@"CFBundlePrimaryIcon"];
    if ([prim[@"CFBundleIconFiles"] isKindOfClass:NSArray.class]) [names addObjectsFromArray:prim[@"CFBundleIconFiles"]];
    if ([prim[@"CFBundleIconName"] isKindOfClass:NSString.class]) [names addObject:prim[@"CFBundleIconName"]];
    if ([info[@"CFBundleIconFiles"] isKindOfClass:NSArray.class]) [names addObjectsFromArray:info[@"CFBundleIconFiles"]];
    [names addObject:@"AppIcon"];

    NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:bundlePath error:nil];
    NSString *best = nil; NSUInteger bestScore = 0;
    for (NSString *f in files) {
        if (![f.pathExtension.lowercaseString isEqualToString:@"png"]) continue;
        BOOL match = NO;
        for (NSString *n in names) if (n.length && [f hasPrefix:[n stringByDeletingPathExtension]]) match = YES;
        if (!match || [f containsString:@"~ipad"]) continue;
        // Ưu tiên 60x60@3x > 60x60@2x > còn lại
        NSUInteger score = 1 + ([f containsString:@"60x60"] ? 10 : 0) + ([f containsString:@"@3x"] ? 3 : [f containsString:@"@2x"] ? 2 : 0);
        if (score > bestScore) { bestScore = score; best = f; }
    }
    return best ? [UIImage imageWithContentsOfFile:[bundlePath stringByAppendingPathComponent:best]] : nil;
}

UIImage *CRXSAppIcon(NSString *bid) {
    static NSCache *cache;
    if (!cache) cache = [NSCache new];
    if (!bid) return nil;
    UIImage *img = [cache objectForKey:bid];
    if (img) return img;

    if ([bid isEqualToString:@"telephony"]) {
        img = CRXSDrawPhoneIcon();
    } else if ([bid isEqualToString:NSBundle.mainBundle.bundleIdentifier]) {
        img = CRXSIconFromBundlePath(NSBundle.mainBundle.bundlePath);
    } else {
        Class LSAP = NSClassFromString(@"LSApplicationProxy");
        id proxy = ((id (*)(id, SEL, NSString *))objc_msgSend)(LSAP, NSSelectorFromString(@"applicationProxyForIdentifier:"), bid);
        NSURL *url = CRXSKV(proxy, @"bundleURL");
        img = CRXSIconFromBundlePath(url.path);
        if (!img) {
            SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
            if ([UIImage respondsToSelector:sel])
                img = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)(UIImage.class, sel, bid, 2, UIScreen.mainScreen.scale);
        }
    }
    if (img) {
        img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal]; // không bị tô màu
        [cache setObject:img forKey:bid];
    }
    return img;
}

static id CRXSKV(id o, NSString *k) { @try { return [o valueForKey:k]; } @catch (__unused id e) { return nil; } }

@interface CRXSAppPickerViewController () <UISearchResultsUpdating>
@property (nonatomic, strong) NSArray<NSDictionary *> *apps, *shown;
@property (nonatomic, strong) UISearchController *search;
@end

@implementation CRXSAppPickerViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Thêm app";
    self.tableView.rowHeight = 56;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(close)];
    self.search = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.search.searchResultsUpdater = self;
    self.search.obscuresBackgroundDuringPresentation = NO;
    self.search.searchBar.placeholder = @"Tìm app";
    self.navigationItem.searchController = self.search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    [self loadApps];
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)loadApps {
    Class WS = NSClassFromString(@"LSApplicationWorkspace");
    id ws = ((id (*)(id, SEL))objc_msgSend)(WS, NSSelectorFromString(@"defaultWorkspace"));
    SEL all = NSSelectorFromString(@"allInstalledApplications");
    if (![ws respondsToSelector:all]) all = NSSelectorFromString(@"allApplications");
    NSArray *proxies = [ws respondsToSelector:all] ? ((NSArray *(*)(id, SEL))objc_msgSend)(ws, all) : @[];

    NSMutableArray *apps = [NSMutableArray array];
    for (id p in proxies) {
        NSString *bid = CRXSKV(p, @"applicationIdentifier") ?: CRXSKV(p, @"bundleIdentifier");
        NSString *type = CRXSKV(p, @"applicationType");
        NSString *name = CRXSKV(p, @"localizedName") ?: bid;
        if (!bid || [self.excluded containsObject:bid]) continue;
        // App người dùng + FaceTime; bỏ app hệ thống ẩn
        if (![type isEqualToString:@"User"] && ![bid isEqualToString:@"com.apple.facetime"]) continue;
        [apps addObject:@{ @"id": bid, @"name": name, @"exe": CRXSKV(p, @"bundleExecutable") ?: @"" }];
    }
    [apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    self.apps = self.shown = apps;
    [self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)sc {
    NSString *q = sc.searchBar.text.lowercaseString;
    if (!q.length) { self.shown = self.apps; }
    else {
        self.shown = [self.apps filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *a, id b) {
            return [[a[@"name"] lowercaseString] containsString:q] || [[a[@"id"] lowercaseString] containsString:q];
        }]];
    }
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return self.shown.count; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"a"] ?:
                         [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"a"];
    NSDictionary *a = self.shown[ip.row];
    c.textLabel.text = a[@"name"];
    c.detailTextLabel.text = a[@"id"];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.image = CRXSAppIcon(a[@"id"]);
    c.imageView.layer.cornerRadius = 8;
    c.imageView.clipsToBounds = YES;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *a = self.shown[ip.row];
    void (^cb)(NSString *, NSString *, NSString *) = self.onPick;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(a[@"id"], a[@"name"], a[@"exe"]); }];
}

@end

void CRXSAddSourceFlow(UIViewController *host, void (^done)(void)) {
    CRXSAppPickerViewController *pk = [CRXSAppPickerViewController new];
    pk.excluded = [CRXSSources(CRXSPrefs()) valueForKey:sID];
    pk.onPick = ^(NSString *bid, NSString *name, NSString *exe) {
        NSMutableDictionary *p = [CRXSPrefs() mutableCopy];
        NSMutableArray *srcs = [CRXSSources(p) mutableCopy];
        [srcs addObject:[@{ sID: bid, sName: name, sOn: @YES } mutableCopy]];
        p[kSources] = srcs;
        CRXSSavePrefs(p);
        BOOL ok = CRXSWriteFilter(srcs);
        if (done) done();

        NSString *msg = ok
            ? [NSString stringWithFormat:@"Cuộc gọi trong %@ sẽ được ghi sau khi app khởi động lại.", name]
            : @"Đã thêm mục nhưng không ghi được file filter. Chạy lệnh:\nchmod 666 /var/jb/Library/MobileSubstrate/DynamicLibraries/CallRecorderXS.plist\nrồi thêm lại.";
        UIAlertController *a = [UIAlertController alertControllerWithTitle:[@"Đã thêm " stringByAppendingString:name]
                                                                   message:msg preferredStyle:UIAlertControllerStyleAlert];
        if (ok && exe.length) {
            [a addAction:[UIAlertAction actionWithTitle:[@"Khởi động lại " stringByAppendingString:name]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *x) { CRXSKillall(@[exe]); }]];
        }
        [a addAction:[UIAlertAction actionWithTitle:@"Để sau" style:UIAlertActionStyleCancel handler:nil]];
        [host presentViewController:a animated:YES completion:nil];
    };
    [host presentViewController:[[UINavigationController alloc] initWithRootViewController:pk] animated:YES completion:nil];
}
