#import "CRXSAppPickerViewController.h"
#import "CRXSShared.h"
#import <objc/message.h>

UIImage *CRXSAppIcon(NSString *bid) {
    static NSCache *cache;
    if (!cache) cache = [NSCache new];
    if (!bid) return nil;
    UIImage *img = [cache objectForKey:bid];
    if (img) return img;
    if ([bid isEqualToString:@"telephony"]) bid = @"com.apple.mobilephone";
    SEL sel = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    if ([UIImage respondsToSelector:sel]) {
        img = ((UIImage *(*)(id, SEL, NSString *, int, CGFloat))objc_msgSend)(UIImage.class, sel, bid, 2, UIScreen.mainScreen.scale);
    }
    if (img) [cache setObject:img forKey:bid];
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
